import CoreModels
import Foundation
import Networking
import Observation
import StudentKit

func phoneText(_ key: String) -> String {
  EmailAuthStrings.text("auth." + key, track: .china)
}

@MainActor @Observable
final class CodeCooldown {
  private let now: () -> Date
  private var deadline: Date?
  private(set) var remaining = 0
  var sent: Bool { deadline != nil }

  init(now: @escaping () -> Date) { self.now = now }

  func start() {
    deadline = now().addingTimeInterval(60)
    remaining = 60
  }

  func clear() {
    deadline = nil
    remaining = 0
  }

  func tick() {
    remaining = max(0, Int((deadline?.timeIntervalSince(now()) ?? 0).rounded(.up)))
  }
}

/// One recipient, code and deadline. Changing a number also invalidates in-flight responses.
@MainActor @Observable
final class StudentPhoneModel {
  enum Mode { case login, register, reset, bind, change, current, setPassword }
  let mode: Mode
  private let cooldown: CodeCooldown
  private var revision = 0
  var account = "" {
    didSet {
      guard oldValue != account else { return }
      revision += 1
      code = ""
      cooldown.clear()
      needsConsent = false
      clearError()
    }
  }
  var password = "" {
    didSet { if password != oldValue { passwordError = nil } }
  }
  var confirmation = ""
  var code = "" {
    didSet { if code != oldValue && conflict == nil { clearError() } }
  }
  var agreed = false {
    didSet { if agreed { needsConsent = false } }
  }
  var remaining: Int { cooldown.remaining }
  private(set) var needsConsent = false
  private(set) var sending = false
  private(set) var submitting = false
  private(set) var error: String?
  private(set) var conflict: AuthErrorCode?
  private(set) var invalidCode = false
  var sent: Bool { cooldown.sent }
  private(set) var current: StudentPhoneModel?
  let hasPassword: Bool
  var invalidRecipient: Bool { error != nil && !invalidCode }
  private(set) var passwordError: String?
  private weak var profile: PhoneAccount?

  init(
    _ mode: Mode, hasPassword: Bool = true, profile: PhoneAccount? = nil,
    now: @escaping () -> Date = Date.init
  ) {
    self.profile = profile
    self.mode = mode
    self.hasPassword = hasPassword
    cooldown = CodeCooldown(now: now)
    if mode == .change && !hasPassword {
      current = StudentPhoneModel(.current, profile: profile, now: now)
    }
  }

  private var emailReset: Bool {
    mode == .reset && GlobalAuthValidation.isValidEmail(account)
  }

  var validRecipient: Bool { mode == .current || MainlandPhone.valid(account) || emailReset }
  var canSend: Bool { validRecipient && remaining == 0 && !sending && !submitting }
  var canSubmit: Bool {
    guard !submitting && !sending && current?.sending != true && conflict == nil else {
      return false
    }
    let validPassword = GlobalAuthValidation.isValidPassword(password)
    if mode == .setPassword { return validPassword && confirmation == password }
    guard validRecipient && GlobalAuthValidation.isValidResetCode(code) else { return false }
    switch mode {
    case .reset: return validPassword
    case .change:
      return hasPassword
        ? GlobalAuthValidation.isValidExistingPassword(password)
        : GlobalAuthValidation.isValidResetCode(current?.code ?? "")
    case .current: return false
    default: return true
    }
  }

  func tick() { cooldown.tick() }

  private func requireConsent() -> Bool {
    needsConsent = (mode == .login || mode == .register) && !agreed
    return !needsConsent
  }

  func send(using session: Session) async {
    guard canSend, requireConsent() else { return }
    let request = revision
    sending = true
    defer { sending = false }
    clearError()
    let phone = "+86" + account
    do {
      switch mode {
      case .login, .register, .reset:
        if emailReset {
          try await session.requestPasswordReset(email: account)
        } else {
          let purpose: StudentCodePurpose =
            mode == .login ? .login : mode == .register ? .register : .reset
          try await session.phoneAuth.sendCode(phone: phone, purpose: purpose)
        }
      case .bind, .change, .current:
        let purpose: AccountCodePurpose =
          mode == .bind ? .bind(phone) : mode == .change ? .change(phone) : .current
        try await session.phoneAuth.sendAccountCode(purpose, token: session.accessToken())
      case .setPassword: return
      }
      guard revision == request else { return }
      cooldown.start()
    } catch {
      if revision == request { await show(error, using: session) }
    }
  }

  @discardableResult
  func submit(using session: Session) async -> Bool {
    guard canSubmit, requireConsent() else { return false }
    submitting = true
    defer { submitting = false }
    clearError()
    current?.clearError()
    let phone = "+86" + account
    do {
      switch mode {
      case .login, .register:
        try await session.signInByCode(phone: phone, code: code, register: mode == .register)
        guard case .authenticated = session.state else { return false }
      case .reset:
        if emailReset {
          try await session.resetPassword(email: account, code: code, newPassword: password)
        } else {
          try await session.phoneAuth.recover(phone: phone, code: code, password: password)
        }
      case .bind:
        try await session.updateStudentAccount(phone: phone, code: code)
      case .change:
        let proof = current.map { PhoneProof.currentCode($0.code) } ?? .password(password)
        try await session.updateStudentAccount(phone: phone, code: code, proof: proof)
      case .setPassword:
        try await session.updateStudentAccount(password: password)
      case .current: return false
      }
      return true
    } catch {
      await show(error, using: session)
      return false
    }
  }

  private func clearError() {
    error = nil
    conflict = nil
    invalidCode = false
    passwordError = nil
  }

  private func show(_ failure: Error, using session: Session) async {
    if case .backend(_, let reason, _) = failure as? AuthRepositoryError {
      if reason == .invalidCurrentOTP, let current {
        current.invalidCode = true
        current.error = phoneText("invalidOTP")
        return
      }
      if reason == .passwordMismatch && mode == .change && hasPassword {
        passwordError = phoneText("wrongPassword")
        return
      }
      // No password field was shown, so another device must have set one meanwhile.
      if let profile, [.alreadyBound, .notBound, .passwordSet, .passwordMismatch].contains(reason) {
        profile.dialog = nil
        await session.preparePhoneAccount(profile, automatic: false)
        if profile.status == .ready { profile.toast = phoneText("accountChanged") }
        return
      }
      invalidCode = reason == .invalidOTP || reason == .invalidResetCode
      if reason == .studentNotFound || reason == .studentPhoneTaken {
        conflict = reason
        if reason == .studentPhoneTaken && mode != .register {
          error = phoneText("occupied")
          return
        }
      }
      if reason == .accountSuspended { return }
    }
    error = GlobalAuthErrorMessage.message(for: failure, buildTrack: .china)
  }
}

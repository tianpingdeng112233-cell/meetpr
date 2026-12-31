import Analytics
import CoreModels
import Foundation
import Networking
import Observation
import StudentKit

@Observable @MainActor
final class StudentPhoneFeature {
  private static let key = "meetpr.studentPhoneAuth"
  private let defaults: UserDefaults
  private let track: MeetPRBuildTrack
  private(set) var enabled: Bool
  private(set) var resolved = false

  init(track: MeetPRBuildTrack = BuildConfig.buildTrack, defaults: UserDefaults = .standard) {
    self.track = track
    self.defaults = defaults
    enabled = track == .china && (defaults.object(forKey: Self.key) as? Bool ?? true)
  }

  func load(_ auth: any AuthRepository) async {
    defer { resolved = true }
    guard track == .china, let phone = auth as? any StudentPhoneRepository else {
      enabled = false
      return
    }
    do {
      let flag = try await phone.phoneEnabled()
      if let flag {
        enabled = flag
        if auth is NetworkingAuthRepository {
          defaults.set(flag, forKey: Self.key)
        }
      } else {
        enabled = defaults.object(forKey: Self.key) as? Bool ?? false
      }
    } catch {
      enabled = defaults.object(forKey: Self.key) as? Bool ?? true
    }
  }
}

extension Session {
  var phoneAuth: any StudentPhoneRepository {
    get throws {
      guard phoneFeature.enabled, let repo = auth as? any StudentPhoneRepository else {
        throw AuthRepositoryError.network
      }
      return repo
    }
  }

  func recordAuth(register: Bool, phone: Bool) {
    guard BuildConfig.buildTrack == .china else { return }
    Analytics.shared.track(
      .studentAction,
      props: [
        "action": .enumCase(register ? "register" : "login"),
        "method": .enumCase(phone ? "phone" : "email"),
      ])
  }

  func signInByCode(phone: String, code: String, register: Bool) async throws {
    let result = try await authenticate {
      try await phoneAuth.authenticate(
        phone: phone, code: code,
        registrationTimezone: register ? currentTimezoneIdentifier() : nil)
    }
    if result != nil { recordAuth(register: register, phone: true) }
  }

  /// The login response can be incomplete. Never use it as evidence of a missing number.
  func refreshStudentAccount() async -> User? {
    let generation = sessionGeneration
    let revision = accountRevision
    guard case .authenticated(var user) = state,
      user.role == .coachedStudent || user.role == .selfTrainStudent,
      let info = try? await phoneAuth.accountInfo(token: accessToken()),
      info.id == user.id, isCurrentSession(generation), revision == accountRevision
    else { return nil }
    user.hasPassword = info.hasPassword ?? true
    user.phone = info.phone ?? info.email ?? (user.phone.contains("@") ? user.phone : "")
    user.name = info.name ?? user.name
    return await persistAccount(user, generation: generation)
  }

  func updateStudentAccount(
    phone: String? = nil, code: String = "", proof: PhoneProof? = nil, password: String? = nil
  ) async throws {
    let generation = sessionGeneration
    let token = try await accessToken()
    let saved: String?
    if let password {
      try await phoneAuth.setPassword(password, token: token)
      saved = nil
    } else if let phone {
      saved = try await phoneAuth.savePhone(phone, code: code, proof: proof, token: token)
    } else {
      throw CancellationError()
    }
    guard isCurrentSession(generation), case .authenticated(var user) = state else {
      throw CancellationError()
    }
    if let saved { user.phone = saved } else { user.hasPassword = true }
    guard await persistAccount(user, generation: generation) != nil else {
      throw CancellationError()
    }
  }

  private func persistAccount(_ user: User, generation: UInt) async -> User? {
    accountRevision += 1
    let revision = accountRevision
    state = .authenticated(user)
    await tokenStore.saveUser(user)
    guard isCurrentSession(generation), revision == accountRevision else { return nil }
    return user
  }
}

extension Session {
  func preparePhoneAccount(_ account: PhoneAccount, automatic: Bool = true) async {
    guard phoneFeature.resolved else { return }
    account.needsPrompt = false
    guard phoneFeature.enabled else {
      await account.finishLookup(.disabled)
      return
    }
    account.status = .checking
    guard let fresh = await refreshStudentAccount(), !Task.isCancelled else {
      account.retryTitle = phoneText("retryAccount")
      account.retry = { [weak self, weak account] in
        guard let self, let account, account.status == .unavailable else { return }
        await self.preparePhoneAccount(account, automatic: false)
      }
      await account.finishLookup(.unavailable)
      return
    }
    account.demo = auth is DemoAuthRepository
    account.numberTitle = phoneText("phone")
    account.passwordTitle = phoneText("setPassword")
    account.linkTitle = phoneText("goLink")
    account.apply(fresh)
    await account.finishLookup(.ready)
    account.needsPrompt =
      automatic && emailRegistrationGeneration != sessionGeneration
      && (fresh.phone.isEmpty || fresh.phone.contains("@"))
  }
}

extension PhoneAccount {
  func apply(_ user: User) {
    hasPassword = user.hasPassword
    masked = MainlandPhone.mask(user.phone)
    if masked != nil { needsPrompt = false }
  }
}

extension Session.State {
  /// Replacing profile details must not rotate the analytics queue for an active login.
  func changesIdentity(from old: Self) -> Bool {
    if case .authenticated(let previous) = old, case .authenticated(let current) = self {
      return previous.id != current.id
    }
    return self != old
  }
}

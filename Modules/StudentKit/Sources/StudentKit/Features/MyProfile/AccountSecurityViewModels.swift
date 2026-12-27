import Foundation
import Observation
import RepositoryContracts

@available(iOS 17.0, macOS 14.0, *)
@Observable
@MainActor
public final class DeleteAccountViewModel {
  public enum State: Equatable {
    case idle
    case deleting
    case failed(String)
  }

  public static let requiredWord = StudentStrings.localized(.accountSecurityViewModels001)

  private weak var selfTrain: SelfTrainStore?
  private(set) var warningID: UUID?
  var showsPendingWarning: Bool { warningID != nil }
  private(set) var uploading = false
  private var check: SelfExitCheck?
  private weak var session: StudentSetSyncSession?
  var unsentCount: Int { check?.pendingCount ?? 0 }

  convenience init(
    account: any AccountRepository, selfTrain: SelfTrainStore?,
    session: StudentSetSyncSession? = nil,
    onDeleted: @escaping @MainActor () async -> Void
  ) {
    self.init(account: account, onDeleted: onDeleted)
    self.selfTrain = selfTrain
    self.session = session
  }

  public var confirmationText = ""
  public private(set) var state: State = .idle

  private let account: any AccountRepository
  private let onDeleted: @MainActor () async -> Void

  public init(
    account: any AccountRepository,
    onDeleted: @escaping @MainActor () async -> Void
  ) {
    self.account = account
    self.onDeleted = onDeleted
  }

  public var canSubmit: Bool {
    confirmationText == Self.requiredWord && state != .deleting && !showsPendingWarning
  }

  public func submit() async {
    await beginSubmission()?.value
  }

  // Reserve the action on the same main-actor turn as the tap, before creating a Task.
  @discardableResult func beginSubmission() -> Task<Void, Never>? {
    guard canSubmit else { return nil }
    state = .deleting
    let check = SelfExitCheck(store: selfTrain, session: session)
    if check.pendingCount > 0 {
      self.check = check
      warningID = UUID()
      state = .idle
      return nil
    }
    return Task { await delete() }
  }

  func cancelPendingWarning() {
    warningID = nil
    check = nil
    uploading = false
  }

  func uploadBeforeDeletion(for warningID: UUID) async {
    guard self.warningID == warningID, !uploading else { return }
    uploading = true
    await check?.upload()
    guard self.warningID == warningID else { return }
    uploading = false
    if check?.pendingCount == 0 { cancelPendingWarning() }
  }

  @discardableResult func confirmDeletion(_ id: UUID) -> Task<Void, Never>? {
    guard id == warningID, !uploading, confirmationText == Self.requiredWord,
      state != .deleting
    else { return nil }
    warningID = nil
    state = .deleting
    return Task { await delete() }
  }

  private func delete() async {
    do {
      try await account.deleteAccount()
      await (selfTrain?.onAccountDeleted ?? onDeleted)()
    } catch {
      state = .failed(StudentStrings.localized(.accountSecurityViewModels002))
    }
  }
}

@available(iOS 17.0, macOS 14.0, *)
@Observable
@MainActor
public final class ChangePasswordViewModel {
  public enum State: Equatable {
    case idle
    case submitting
    case saved
    case failed(String)
  }

  public var oldPassword = ""
  public var newPassword = ""
  public var confirmPassword = ""
  public private(set) var state: State = .idle

  private let account: any AccountRepository

  public init(account: any AccountRepository) {
    self.account = account
  }

  public var localValidationMessage: String? {
    if !newPassword.isEmpty, newPassword.count < 8 {
      return StudentStrings.localized(.accountSecurityViewModels003)
    }
    if !confirmPassword.isEmpty, newPassword != confirmPassword {
      return StudentStrings.localized(.accountSecurityViewModels004)
    }
    return nil
  }

  public var canSubmit: Bool {
    !oldPassword.isEmpty && newPassword.count >= 8 && newPassword == confirmPassword
      && state != .submitting
  }

  public func submit() async {
    guard canSubmit else { return }
    state = .submitting
    do {
      try await account.changePassword(old: oldPassword, new: newPassword)
      state = .saved
    } catch AccountRepositoryError.passwordMismatch {
      state = .failed(StudentStrings.localized(.accountSecurityViewModels005))
    } catch {
      state = .failed(StudentStrings.localized(.accountSecurityViewModels006))
    }
  }
}

import Foundation

/// One owner per configured core. A suspended retry cannot resurrect a revoked permit.
final class CollectionPermit: @unchecked Sendable {
  private let lock = NSLock()
  private var revoked = false
  private let requiresAccount: Bool?
  private let consent: @Sendable () -> Bool

  let owner: UUID
  let account: UUID?
  private var ownsCrashCapture = false

  init(
    owner: UUID = UUID(), account: UUID? = nil, requiresAccount: Bool? = nil,
    consent: @escaping @Sendable () -> Bool = { true }
  ) {
    self.owner = owner
    self.account = account
    self.requiresAccount = requiresAccount
    self.consent = consent
  }

  var active: Bool { lock.withLock { !revoked } && consent() }
  func capture<T>(_ operation: () -> T) -> T? {
    lock.withLock {
      guard !revoked, consent() else { return nil }
      ownsCrashCapture = true
      return operation()
    }
  }

  func revoke() {
    lock.withLock {
      revoked = true
      if ownsCrashCapture { CrashCapture.disable() }
    }
  }
  func permits(token: String?) -> Bool {
    active && (requiresAccount == nil || requiresAccount == (token?.isEmpty == false))
  }
}

extension String {
  var feedbackLimit: String {
    var size = 0
    return String(
      prefix { character in
        size += character.utf16.count
        return size <= 500
      })
  }
}

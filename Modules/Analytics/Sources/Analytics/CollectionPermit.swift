import Foundation

/// One owner per configured core. A suspended retry cannot resurrect a revoked permit.
final class CollectionPermit: @unchecked Sendable {
  private let lock = NSLock()
  private let writeLock = NSLock()
  private var revoked = false
  private let requiresAccount: Bool?
  private let consent: @Sendable () -> Bool

  let owner: UUID
  let account: UUID?
  private var ownsCrashCapture = false
  private var requests: [UUID: Task<(Data, URLResponse), Error>] = [:]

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

  private func whileActive<T>(_ operation: () -> T) -> T? {
    lock.withLock {
      guard !revoked, consent() else { return nil }
      return operation()
    }
  }

  func writeIfActive(_ write: () -> Void) {
    writeLock.withLock {
      guard active else { return }
      write()
    }
  }

  func capture<T>(_ operation: () -> T) -> T? {
    whileActive {
      ownsCrashCapture = true
      return operation()
    }
  }

  func guardedTransport(_ transport: @escaping EventTransport) -> EventTransport {
    { [self] request, body in
      let id = UUID()
      let pending = whileActive {
        let task = Task {
          try Task.checkCancellation()
          guard active else { throw CancellationError() }
          return try await transport(request, body)
        }
        requests[id] = task
        return task
      }
      guard let task = pending else { throw CancellationError() }
      defer { lock.withLock { requests[id] = nil } }
      return try await withTaskCancellationHandler {
        try await task.value
      } onCancel: {
        task.cancel()
      }
    }
  }

  func revoke() {
    let pending = lock.withLock {
      revoked = true
      if ownsCrashCapture { CrashCapture.disable() }
      return requests.values
    }
    for request in pending { request.cancel() }
    // Wait for the last file write only after closing the gate and cancelling uploads.
    writeLock.withLock {}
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

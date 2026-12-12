import Foundation

/// Captured once before the first send. A token rotation stays in the same
/// session, while logout and a fresh login invalidate the entire request.
public struct RequestAuthorization: Sendable {
  public let isCurrent: @MainActor @Sendable () -> Bool
  private let recovery: @MainActor @Sendable () async throws -> String

  public init(
    isCurrent: @escaping @MainActor @Sendable () -> Bool,
    recover: @escaping @MainActor @Sendable () async throws -> String
  ) {
    self.isCurrent = isCurrent
    recovery = recover
  }

  @MainActor func validate() throws {
    guard isCurrent() else { throw CancellationError() }
  }

  @MainActor func recover() async throws -> String {
    try validate()
    return try await recovery()
  }
}

public struct AuthorizationFailure: Sendable {
  public let error: APIError
  public let token: String
  public let authorization: RequestAuthorization?
}

final class AuthorizationStore: @unchecked Sendable {
  private let lock = NSLock()
  private var handler: APIClient.Authorize?

  func set(_ handler: @escaping APIClient.Authorize) {
    lock.lock()
    self.handler = handler
    lock.unlock()
  }

  func capture(for token: String?) async throws -> RequestAuthorization? {
    guard let token, let authorize = authorizer() else { return nil }
    return try await authorize(token)
  }

  private func authorizer() -> APIClient.Authorize? {
    lock.lock()
    let handler = handler
    lock.unlock()
    return handler
  }
}

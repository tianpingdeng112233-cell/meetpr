import CoreModels
import Foundation

/// Authentication failures can also reach a request through its 401 recovery callback.
public protocol SessionAuthenticationError: Error {}

public enum SessionStateReaderError: SessionAuthenticationError, Equatable, Sendable {
  case authenticationExpired
  case missingAccessToken
  case missingCurrentUser
}

public protocol SessionStateReader: Sendable {
  func accessToken() async throws -> String
  func currentUser() async throws -> User
}

extension URLError {
  /// Transport failures for which a previously authenticated offline read is safe.
  public var isConnectivityFailure: Bool {
    switch code {
    case .notConnectedToInternet, .networkConnectionLost, .timedOut,
      .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
      .dataNotAllowed, .internationalRoamingOff:
      true
    default: false
    }
  }
}

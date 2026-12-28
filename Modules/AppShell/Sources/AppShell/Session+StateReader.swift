import CoreModels
import Foundation
import Networking

@available(iOS 17.0, macOS 14.0, *)
extension Session: SessionStateReader {
  public func accessToken() async throws -> String {
    let generation = sessionGeneration
    guard case .authenticated = state else {
      throw SessionStateReaderError.missingAccessToken
    }
    guard let accessToken = await tokenStore.accessToken() else {
      throw SessionStateReaderError.missingAccessToken
    }
    guard isCurrentSession(generation) else {
      throw SessionStateReaderError.missingAccessToken
    }
    rememberAccessToken(accessToken)
    if Self.shouldRefresh(accessToken: accessToken) {
      return try await refreshForRequest()
    }
    return accessToken
  }

  /// Only request callers consume transport errors. Bootstrap keeps the auth classification.
  func refreshForRequest() async throws -> String {
    do {
      return try await refreshAccessToken()
    } catch AuthRepositoryError.network(let code?) {
      try Task.checkCancellation()
      throw URLError(code)
    }
  }

  public func currentUser() async throws -> User {
    switch state {
    case .authenticated(let user):
      return user
    case .anonymous, .authenticating:
      throw SessionStateReaderError.missingCurrentUser
    }
  }

  private static func shouldRefresh(accessToken: String, now: Date = Date()) -> Bool {
    guard let expiration = expirationDate(fromJWT: accessToken) else {
      return false
    }
    return expiration.timeIntervalSince(now) <= 60
  }

  private static func expirationDate(fromJWT token: String) -> Date? {
    let segments = token.split(separator: ".")
    guard
      segments.count >= 2,
      let data = base64URLDecoded(String(segments[1])),
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let exp = object["exp"] as? TimeInterval
    else {
      return nil
    }
    return Date(timeIntervalSince1970: exp)
  }

  private static func base64URLDecoded(_ value: String) -> Data? {
    var base64 =
      value
      .replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
    let padding = base64.count % 4
    if padding > 0 {
      base64 += String(repeating: "=", count: 4 - padding)
    }
    return Data(base64Encoded: base64)
  }
}

import CoreModels
import Foundation
import Networking

extension RootView {
  enum AuthenticatedDestination: Equatable {
    case login
    case coach
    case studentBehindE1RMGate
  }

  static func authenticatedDestination(for role: UserRole) -> AuthenticatedDestination {
    guard BuildConfig.allowsAppLogin(for: role) else { return .login }
    return role == .coach ? .coach : .studentBehindE1RMGate
  }

  static func isCoachInvitation(_ url: URL, base: URL) -> Bool {
    url.scheme == base.scheme && url.host == base.host && url.port == base.port
      && url.deletingLastPathComponent().path == base.appending(path: "i").path
      && InviteCodeFormat.isValid(url.lastPathComponent.uppercased())
  }

  func receiveInvitation(_ url: URL) {
    if Self.isCoachInvitation(url, base: BuildConfig.backendBaseURL) {
      coachInvitation = true
    }
  }
}

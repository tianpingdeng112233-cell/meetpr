import CoreModels
import Foundation
import Networking

@available(iOS 17.0, macOS 14.0, *)
public actor DemoTokenStore: TokenStoring {
  private var user: User?

  public init(user: User = DemoUserSeed.coach) {
    self.user = user
  }

  /// Model an upgrade from the coach demo once per install. Recreating its rejected
  /// credential fixture on every launch would make a cleared session reappear.
  public static func forLaunch(user: User, defaults: UserDefaults = .standard) -> any TokenStoring {
    guard !BuildConfig.allowsAppLogin(for: user.role) else { return DemoTokenStore(user: user) }
    let key = "demo.didSeedLegacyCoachSession"
    guard !defaults.bool(forKey: key) else { return InMemoryTokenStore() }
    defaults.set(true, forKey: key)
    return DemoTokenStore(user: user)
  }

  public func save(access: String, refresh: String) async {}

  public func saveUser(_ user: User) async {}

  public func accessToken() async -> String? {
    user == nil ? nil : DemoUserSeed.accessToken
  }

  public func refreshToken() async -> String? {
    user == nil ? nil : DemoUserSeed.refreshToken
  }

  public func cachedUser() async -> User? {
    user
  }

  public func clear() async {
    if let user, !BuildConfig.allowsAppLogin(for: user.role) { self.user = nil }
  }
}

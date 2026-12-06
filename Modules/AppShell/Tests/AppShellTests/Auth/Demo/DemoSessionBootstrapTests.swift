import Foundation
import Testing

@testable import AppShell

@MainActor
@available(iOS 17.0, macOS 14.0, *)
@Test func demoSessionBootstrapBlocksSeededCoach() async throws {
  let suite = "DemoSessionBootstrapTests.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  func launch() -> Session {
    Session(
      auth: DemoAuthRepository(),
      tokenStore: DemoTokenStore.forLaunch(user: DemoUserSeed.coach, defaults: defaults))
  }
  let session = launch()

  await session.bootstrap()

  #expect(session.state == .anonymous)
  #expect(session.loginBlockReason == .studentAccountRequired)

  let relaunched = launch()
  await relaunched.bootstrap()
  #expect(relaunched.state == .anonymous)
  #expect(relaunched.loginBlockReason == nil)
}

@MainActor
@available(iOS 17.0, macOS 14.0, *)
@Test func demoSessionRefreshDoesNotThrow() async throws {
  let repository = DemoAuthRepository()

  let tokens = try await repository.refresh(refreshToken: DemoUserSeed.refreshToken)

  #expect(
    tokens
      == TokenPair(
        accessToken: DemoUserSeed.accessToken,
        refreshToken: DemoUserSeed.refreshToken
      ))
}

@MainActor
@available(iOS 17.0, macOS 14.0, *)
@Test func demoSessionLogoutIsLocalAndFreshBootstrapRestoresStudent() async {
  let store = DemoTokenStore(user: DemoUserSeed.coachedStudent)
  let session = Session(auth: DemoAuthRepository(), tokenStore: store)

  await session.bootstrap()
  await session.logout()

  #expect(session.state == .anonymous)
  #expect(await store.cachedUser() == DemoUserSeed.coachedStudent)

  let freshSession = Session(auth: DemoAuthRepository(), tokenStore: store)
  await freshSession.bootstrap()

  #expect(freshSession.state == .authenticated(DemoUserSeed.coachedStudent))
}

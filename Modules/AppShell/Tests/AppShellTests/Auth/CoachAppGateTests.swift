import CoreModels
import Foundation
import Networking
import Testing

@testable import AppShell

@MainActor
@Test(arguments: InteractiveLoginChannel.allCases)
func coachLoginDiscardsCredentials(channel: InteractiveLoginChannel) async throws {
  let user = AuthTestSupport.user(role: .coach)
  let repository = GlobalAuthRepositorySpy(user: user)
  let store = WriteDetectingTokenStore()
  let session = Session(auth: repository, tokenStore: store)

  try await channel.signIn(using: session)

  #expect(session.state == .anonymous)
  #expect(session.loginBlockReason == .studentAccountRequired)
  #expect(await store.accessToken() == nil)
  #expect(await store.refreshToken() == nil)
  #expect(await store.cachedUser() == nil)
}

@MainActor
@Test func cachedCoachIsBlockedBeforeRefresh() async {
  let user = AuthTestSupport.user(role: .coach)
  let repository = GlobalAuthRepositorySpy(user: user)
  let service = "app.meetpr.tests.\(UUID().uuidString)"
  let store = KeychainTokenStore(serviceName: service)
  await store.save(access: "old-access", refresh: "old-refresh")
  await store.saveUser(user)
  func launch() -> Session {
    Session(auth: repository, tokenStore: KeychainTokenStore(serviceName: service))
  }

  let session = launch()
  await session.bootstrap()

  #expect(session.state == .anonymous)
  #expect(session.loginBlockReason == .studentAccountRequired)
  #expect(await store.accessToken() == nil)
  #expect(await store.refreshToken() == nil)
  #expect(await store.cachedUser() == nil)
  #expect(await repository.refreshCount == 0)
  await session.bootstrap()
  #expect(session.loginBlockReason == .studentAccountRequired)
  let relaunched = launch()
  await relaunched.bootstrap()
  #expect(relaunched.state == .anonymous)
  #expect(relaunched.loginBlockReason == nil)
  await store.clear()
}

@MainActor
@Test func bootstrapRetriesWhenStudentCredentialsBecomeAvailable() async {
  let user = AuthTestSupport.user(role: .coachedStudent)
  let repository = GlobalAuthRepositorySpy(user: user)
  let store = InMemoryTokenStore()
  let session = Session(auth: repository, tokenStore: store)
  await session.bootstrap()
  #expect(session.state == .anonymous)

  await store.save(access: "old-access", refresh: "old-refresh")
  await store.saveUser(user)
  await session.bootstrap()

  #expect(session.state == .authenticated(user))
  #expect(session.loginBlockReason == nil)
}

@MainActor
@Test func coachHasNoAuthenticatedRoute() {
  #expect(RootView.authenticatedDestination(for: .coach) != .coach)
}

@MainActor
@Test func blockedLoginOffersStudentRegistrationAndClearsOnRetry() async throws {
  let coach = AuthTestSupport.user(role: .coach)
  let student = AuthTestSupport.user(role: .selfTrainStudent)
  let repository = GlobalAuthRepositorySpy(user: coach, emailLoginUsers: [coach, student])
  let store = InMemoryTokenStore()
  let session = Session(auth: repository, tokenStore: store)
  let viewModel = GlobalLoginViewModel()
  viewModel.email = "old@example.com"
  viewModel.password = "password123"

  viewModel.hasAgreed = true
  await viewModel.signInWithEmail(using: session)
  #expect(
    viewModel.blockedAccountMessage(for: session.loginBlockReason)
      == "Coach accounts can't sign in to the app.")
  await viewModel.signInWithEmail(using: session)
  #expect(viewModel.blockedAccountMessage(for: session.loginBlockReason) == nil)
  #expect(session.state == .authenticated(student))
  #expect(await store.cachedUser() == student)
  #expect(await store.accessToken() == "access")
  #expect(await store.refreshToken() == "refresh")
}

@MainActor
@Test(.enabled(if: BuildConfig.coachAppEnabled))
func enabledCoachAppRestoresCoachDestination() async throws {
  let user = AuthTestSupport.user(role: .coach)
  let repository = GlobalAuthRepositorySpy(user: user)
  let store = InMemoryTokenStore()
  let session = Session(auth: repository, tokenStore: store)
  try await InteractiveLoginChannel.email.signIn(using: session)
  #expect(session.state == .authenticated(user))
  let relaunched = Session(auth: repository, tokenStore: store)
  await relaunched.bootstrap()
  #expect(relaunched.state == .authenticated(user))
  #expect(RootView.authenticatedDestination(for: user.role) == .coach)
}

private struct WriteDetectingTokenStore: TokenStoring {
  private let store = InMemoryTokenStore()

  func save(access: String, refresh: String) async {
    Issue.record("Blocked tokens reached persistent storage")
    await store.save(access: access, refresh: refresh)
  }

  func saveUser(_ user: User) async {
    Issue.record("Blocked user reached persistent storage")
    await store.saveUser(user)
  }

  func accessToken() async -> String? { await store.accessToken() }
  func refreshToken() async -> String? { await store.refreshToken() }
  func cachedUser() async -> User? { await store.cachedUser() }
  func clear() async { await store.clear() }
}

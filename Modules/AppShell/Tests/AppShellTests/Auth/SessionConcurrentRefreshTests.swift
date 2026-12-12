import CoreModels
import Foundation
import Networking
import Testing

@testable import AppShell

@MainActor
@Test func concurrentExpiredAccessTokensRotateAndPersistOnlyOnce() async throws {
  let server = RefreshServer()
  let api = APIClient { request in try await server.respond(to: request) }
  let store = PausedTokenStore()
  let session = Session(auth: NetworkingAuthRepository(api: api), tokenStore: store)
  try await session.login(phone: "first", password: UUID().uuidString)
  let calls = (0..<10).map { _ in Task { try await session.accessToken() } }
  let deadline = ContinuousClock.now + .seconds(3)
  while await store.reads < calls.count && ContinuousClock.now < deadline { await Task.yield() }
  await store.releaseRefresh()
  for call in calls {
    let access = try await call.value
    #expect(access == "rotated")
  }
  let refreshes = await server.calls
  let reads = await store.refreshReads
  let saves = await store.refreshSaves
  #expect(refreshes == 1)
  #expect(reads == 1)
  #expect(saves == 1)
}

private actor RefreshServer {
  private(set) var calls = 0

  func respond(to request: URLRequest) throws -> APIResponse {
    switch request.url?.path {
    case Endpoint.authLogin.path:
      let expired = Data(#"{"exp":0}"#.utf8).base64EncodedString()
      let data = try AuthTestSupport.authResultData(
        role: .coachedStudent, accessToken: "header.\(expired).expired")
      return APIResponse(data: data, statusCode: 200)
    case Endpoint.authRefresh.path:
      calls += 1
      let data = try AuthTestSupport.refreshData(accessToken: "rotated")
      return APIResponse(data: data, statusCode: 200)
    default:
      throw URLError(.badURL)
    }
  }
}

private actor PausedTokenStore: TokenStoring {
  private var access: String?
  private var refresh: String?
  private var paused = true
  private var waiting: [CheckedContinuation<Void, Never>] = []
  private(set) var reads = 0
  private(set) var refreshReads = 0
  private(set) var refreshSaves = 0

  func accessToken() async -> String? {
    reads += 1
    return access
  }

  func refreshToken() async -> String? {
    refreshReads += 1
    if paused { await withCheckedContinuation { waiting.append($0) } }
    return refresh
  }

  func releaseRefresh() {
    paused = false
    for continuation in waiting { continuation.resume() }
    waiting.removeAll()
  }

  func save(access: String, refresh: String) async {
    if access == "rotated" { refreshSaves += 1 }
    self.access = access
    self.refresh = refresh
  }

  func clear() async {
    access = nil
    refresh = nil
  }

  func saveUser(_ user: User) async {}
  func cachedUser() async -> User? { nil }
}

@MainActor
@Test func newLoginCancelsEarlierRefreshBeforeItCanUseStoredCredentials() async throws {
  let server = RefreshServer()
  let api = APIClient { request in try await server.respond(to: request) }
  let store = PausedTokenStore()
  let session = Session(auth: NetworkingAuthRepository(api: api), tokenStore: store)
  try await session.login(phone: "first", password: UUID().uuidString)
  let original = Task { try await session.accessToken() }
  let deadline = ContinuousClock.now + .seconds(3)
  while await store.refreshReads == 0 && ContinuousClock.now < deadline { await Task.yield() }
  let attempts = await store.refreshReads
  await session.logout()
  try await session.login(phone: "first", password: UUID().uuidString)
  let replacement = try await session.currentUser()
  await store.releaseRefresh()
  #expect(attempts == 1)
  await #expect(throws: CancellationError.self) { _ = try await original.value }
  #expect(await server.calls == 0)
  #expect(await store.refreshSaves == 0)
  #expect(session.state == .authenticated(replacement))
}

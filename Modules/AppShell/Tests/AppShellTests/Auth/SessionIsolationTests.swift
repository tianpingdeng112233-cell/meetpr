import Foundation
import Testing

@testable import AppShell
@testable import Networking

enum DelayedWeightResult: CaseIterable, Sendable {
  case success, unauthorized, suspended, offline
}

@MainActor
@Test(arguments: DelayedWeightResult.allCases, [1, 2])
func previousSessionCannotRetryWeightWriteWithNewCredentials(
  result: DelayedWeightResult, attempt: Int
) async throws {
  let server = PendingWeightServer(attempt: attempt, result: result)
  let client = APIClient { _ in try await server.respond() }
  let session = Session(auth: InMemoryAuthRepository(), tokenStore: InMemoryTokenStore())
  session.bind(to: client)
  try await session.signup(phone: "first", password: UUID().uuidString, role: .coachedStudent)
  let token = try await session.accessToken()
  let write = Task {
    try await client.saveBodyWeight(on: "2026-12-12", kilograms: 75, accessToken: token)
  }
  try await server.waitForRequest()
  await session.logout()
  try await session.signup(phone: "second", password: UUID().uuidString, role: .coachedStudent)
  let replacement = try await session.currentUser()
  await server.release()
  await #expect(throws: CancellationError.self) { _ = try await write.value }
  let requests = await server.requests
  #expect(requests == attempt)
  #expect(session.state == .authenticated(replacement))
  #expect(!session.showsSuspensionNotice)
}

@MainActor
@Test func loggingBackIntoSameAccountDiscardsAnEarlierWeightResponse() async throws {
  let server = PendingWeightServer(attempt: 1, result: .success)
  let client = APIClient { _ in try await server.respond() }
  let session = Session(auth: InMemoryAuthRepository(), tokenStore: InMemoryTokenStore())
  session.bind(to: client)
  let password = UUID().uuidString
  try await session.signup(phone: "first", password: password, role: .coachedStudent)
  let token = try await session.accessToken()
  let write = Task {
    try await client.saveBodyWeight(on: "2026-12-12", kilograms: 75, accessToken: token)
  }
  try await server.waitForRequest()
  await session.logout()
  try await session.login(phone: "first", password: password)
  await server.release()
  await #expect(throws: CancellationError.self) { _ = try await write.value }
  await #expect(throws: CancellationError.self) {
    _ = try await client.bodyWeights(accessToken: token)
  }
  #expect(await server.requests == 1)
}

@MainActor
@Test func currentSessionAcceptsARequestPreparedBeforeTokenRotation() async throws {
  let session = Session(auth: InMemoryAuthRepository(), tokenStore: InMemoryTokenStore())
  try await session.signup(phone: "first", password: UUID().uuidString, role: .coachedStudent)
  let original = try await session.accessToken()
  let rotated = try await session.recoverAccessToken(rejectedAccessToken: original)
  let client = APIClient { request in
    guard request.value(forHTTPHeaderField: "Authorization") == "Bearer " + rotated else {
      return APIResponse(data: Data(), statusCode: 401)
    }
    return APIResponse(data: Data(#"{"records":[]}"#.utf8), statusCode: 200)
  }
  session.bind(to: client)
  let records = try await client.bodyWeights(accessToken: original)
  #expect(records.records.isEmpty)
  #expect(try await session.accessToken() == rotated)
}

@MainActor
@Test func finalUnauthorizedResponseEndsCurrentSession() async throws {
  let client = APIClient { _ in APIResponse(data: Data(), statusCode: 401) }
  let session = Session(auth: InMemoryAuthRepository(), tokenStore: InMemoryTokenStore())
  session.bind(to: client)
  try await session.signup(phone: "first", password: UUID().uuidString, role: .coachedStudent)
  let token = try await session.accessToken()
  await #expect(throws: APIError.authInvalid) {
    _ = try await client.bodyWeights(accessToken: token)
  }
  let deadline = ContinuousClock.now + .seconds(3)
  while session.state != .anonymous && ContinuousClock.now < deadline { await Task.yield() }
  #expect(session.state == .anonymous)
  #expect(!session.showsSuspensionNotice)
}

private actor PendingWeightServer {
  private(set) var requests = 0
  private var pending: CheckedContinuation<Void, Never>?
  private let attempt: Int
  private let result: DelayedWeightResult

  init(attempt: Int, result: DelayedWeightResult) {
    self.attempt = attempt
    self.result = result
  }

  func respond() async throws -> APIResponse {
    requests += 1
    if requests < attempt { return APIResponse(data: Data(), statusCode: 401) }
    if requests == attempt { await withCheckedContinuation { pending = $0 } }
    switch result {
    case .success:
      let data = Data(#"{"record":{"recorded_on":"2026-12-12","weight_kg":"75.00"}}"#.utf8)
      return APIResponse(data: data, statusCode: 200)
    case .unauthorized:
      return APIResponse(data: Data(), statusCode: 401)
    case .suspended:
      return APIResponse(data: Data(#"{"error":"ACCOUNT_SUSPENDED"}"#.utf8), statusCode: 401)
    case .offline:
      throw URLError(.notConnectedToInternet)
    }
  }

  func waitForRequest() async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while pending == nil && ContinuousClock.now < deadline { await Task.yield() }
    try #require(pending != nil)
  }

  func release() {
    pending?.resume()
    pending = nil
  }
}

@MainActor
@Test func loggedOutCleanupUsesOriginalCredentialsWithoutReplaying() async throws {
  let store = InMemoryTokenStore()
  let captured = RequestCapture()
  let orphan = UUID()
  let client = APIClient { request in
    #expect(request.url?.path == "/uploads/\(orphan.uuidString)")
    await captured.record(request)
    return APIResponse(data: Data(), statusCode: 204)
  }
  let session = Session(auth: InMemoryAuthRepository(), tokenStore: store) {
    guard let token = await store.accessToken() else { return }
    await #expect(throws: CancellationError.self) {
      try await client.deleteNoContent(path: "/uploads/unrelated", accessToken: token)
    }
    await cleanupChatAttachment(orphan, completed: true, apiClient: client, accessToken: token)
  }
  session.bind(to: client)
  try await session.signup(phone: "first", password: UUID().uuidString, role: .coachedStudent)
  let token = try await session.accessToken()
  await session.logout()
  let request = try #require(await captured.request())
  #expect(request.value(forHTTPHeaderField: "authorization") == "Bearer " + token)
  await #expect(throws: CancellationError.self) {
    try await client.deleteNoContent(path: "/uploads/orphan", accessToken: token)
  }
}

@MainActor
@Test func storedCredentialsAloneCannotAuthorizeARequestBeforeSessionRestore() async throws {
  let store = InMemoryTokenStore(access: "stored", refresh: "cached")
  let client = APIClient { _ in
    Issue.record("Unrestored account must never reach the transport")
    return APIResponse(data: Data(), statusCode: 204)
  }
  let session = Session(auth: InMemoryAuthRepository(), tokenStore: store)
  session.bind(to: client)
  await #expect(throws: CancellationError.self) {
    try await client.deleteNoContent(path: "/uploads/orphan", accessToken: "stored")
  }
}

@MainActor
@Test(arguments: [1, 2])
func identicalCredentialsAfterLoginDoNotRevivePendingRequests(attempt: Int) async throws {
  let server = PendingWeightServer(attempt: attempt, result: .unauthorized)
  let login = try AuthTestSupport.authResultData(role: .coachedStudent)
  let rotated = try AuthTestSupport.refreshData(accessToken: "access-token")
  let client = APIClient { request in
    switch request.url?.path {
    case Endpoint.authLogin.path: return APIResponse(data: login, statusCode: 200)
    case Endpoint.authRefresh.path: return APIResponse(data: rotated, statusCode: 200)
    default: return try await server.respond()
    }
  }
  let session = Session(
    auth: NetworkingAuthRepository(api: client), tokenStore: InMemoryTokenStore())
  session.bind(to: client)
  let password = UUID().uuidString
  try await session.login(phone: "first", password: password)
  let token = try await session.accessToken()
  let write = Task {
    try await client.saveBodyWeight(on: "2026-12-12", kilograms: 75, accessToken: token)
  }
  try await server.waitForRequest()
  await session.logout()
  try await session.login(phone: "first", password: password)
  let current = try await session.currentUser()
  #expect(try await session.accessToken() == token)
  await server.release()
  await #expect(throws: CancellationError.self) { _ = try await write.value }
  #expect(await server.requests == attempt)
  #expect(session.state == .authenticated(current))
}

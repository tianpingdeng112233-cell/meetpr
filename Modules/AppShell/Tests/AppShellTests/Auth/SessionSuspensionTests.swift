import CoreModels
import Foundation
import Networking
import SwiftUI
import Testing
import ViewInspector

@testable import AppShell
@testable import StudentKit

@MainActor
@Test func suspensionNoticeDirectsUsersToTheSupportForm() throws {
  let inspected = try SuspensionNotice(
    isPresented: .constant(true), buildTrack: .china, openURL: { _ in }
  ).inspect()
  let text = try inspected.find(text: AppShellStrings.suspensionContact).string()
  let message = try LocalizationCatalogTestSupport.simplifiedChineseSource(
    text, key: "appShell.suspensionContact")
  #expect(message.contains("meetpr.cn/support/"))
  #expect(!message.contains("@"))
}

@MainActor
@Test(arguments: [MeetPRBuildTrack.china, .global], ["zh-Hans", "zh-Hant", "en"])
func suspensionContactLinkDismissesNoticeAndOpensSupport(track: MeetPRBuildTrack, language: String)
  throws
{
  var presented = true
  var openedURLs: [URL] = []
  let localized = try LocalizationCatalogTestSupport.source(
    AppShellStrings.suspensionContact, key: "appShell.suspensionContact", language: language)
  #expect(!localized.contains("from=app"))
  let notice = SuspensionNotice(
    isPresented: Binding(get: { presented }, set: { presented = $0 }),
    buildTrack: track, openURL: { openedURLs.append($0) }, message: localized)
  let body = try notice.inspect().find(text: localized)
  let message = try body.attributedString()
  let linkAttribute = AttributeScopes.FoundationAttributes.LinkAttribute.self
  let links = message.runs.filter { $0[linkAttribute] != nil }
  try #require(links.count == 1)
  let link = try #require(links.first)
  #expect(String(message[link.range].characters) == "meetpr.cn/support/")
  let destination = try #require(link[linkAttribute])
  #expect(destination.absoluteString == expectedSupportURL(for: track))
  try body.environment(\.openURL)(destination)
  #expect(!presented)
  #expect(openedURLs == [destination])
}

@MainActor
@Test func suspendedStudentReturnsToLoginAfterAuthenticatedRequest() async throws {
  let login = try AuthTestSupport.authResultData(role: .coachedStudent)
  let suspended = try AuthTestSupport.errorData(code: "ACCOUNT_SUSPENDED")
  let api = APIClient { request in
    switch request.url?.path {
    case Endpoint.authLogin.path: APIResponse(data: login, statusCode: 200)
    case "/conversations": APIResponse(data: suspended, statusCode: 401)
    default: throw URLError(.badURL)
    }
  }
  let store = InMemoryTokenStore()
  let session = Session(auth: NetworkingAuthRepository(api: api), tokenStore: store)
  session.bind(to: api)
  try await session.login(phone: "13800000001", password: "password123")
  let token = try #require(await store.accessToken())
  await #expect(throws: (any Error).self) {
    _ = try await api.getResponse(path: "/conversations", accessToken: token)
  }

  let clock = ContinuousClock()
  let deadline = clock.now + .seconds(1)
  while session.state != .anonymous && clock.now < deadline {
    try await Task.sleep(for: .milliseconds(10))
  }
  #expect(session.state == .anonymous)
  #expect(session.showsSuspensionNotice)
  #expect(await store.refreshToken() == nil)
  try checkSuspensionAction(session: session, track: .china, leaveMessage: true)
}

@MainActor
@Test(arguments: [MeetPRBuildTrack.china, .global], [true, false])
func suspendedEmailLoginPresentsSuspensionNotice(track: MeetPRBuildTrack, leaveMessage: Bool)
  async throws
{
  let suspended = try AuthTestSupport.errorData(code: "ACCOUNT_SUSPENDED")
  let api = APIClient { _ in APIResponse(data: suspended, statusCode: 403) }
  let session = Session(auth: NetworkingAuthRepository(api: api), tokenStore: InMemoryTokenStore())
  await #expect(throws: (any Error).self) {
    try await session.loginWithEmail(email: "student@example.com", password: "password123")
  }
  #expect(session.state == .anonymous)
  #expect(session.showsSuspensionNotice)
  try checkSuspensionAction(session: session, track: track, leaveMessage: leaveMessage)
}

private func expectedSupportURL(for track: MeetPRBuildTrack) -> String {
  switch track {
  case .china: "https://meetpr.cn/support/?from=app"
  case .global: "https://meetpr.cn/support/"
  }
}

@MainActor
private func checkSuspensionAction(
  session: Session, track: MeetPRBuildTrack, leaveMessage: Bool
) throws {
  var openedURLs: [URL] = []
  let notice = SuspensionNotice(
    isPresented: Bindable(session).showsSuspensionNotice, buildTrack: track,
    openURL: { openedURLs.append($0) })
  let inspected = try notice.inspect()
  let label = leaveMessage ? AppShellStrings.leaveMessage : AppShellStrings.acknowledge
  try inspected.find(button: label).tap()
  #expect(!session.showsSuspensionNotice)
  let expectedURLs = leaveMessage ? [expectedSupportURL(for: track)] : []
  #expect(openedURLs.map(\.absoluteString) == expectedURLs)
}

@MainActor
@Test(arguments: [true, false])
func refreshRejectionShowsNoticeOnlyWhenSuspended(suspended: Bool) async throws {
  let login = try AuthTestSupport.authResultData(role: .coachedStudent)
  let payload =
    suspended
    ? #"{"error":"AUTH_INVALID_REFRESH","reason":"ACCOUNT_SUSPENDED"}"#
    : #"{"error":"AUTH_INVALID_REFRESH"}"#
  let api = APIClient { request in
    request.url?.path == Endpoint.authLogin.path
      ? APIResponse(data: login, statusCode: 200)
      : APIResponse(data: Data(payload.utf8), statusCode: 401)
  }
  let store = InMemoryTokenStore()
  let session = Session(auth: NetworkingAuthRepository(api: api), tokenStore: store)
  try await session.login(phone: "13800000001", password: "password123")
  let token = try #require(await store.accessToken())
  await #expect(throws: SessionStateReaderError.authenticationExpired) {
    _ = try await session.recoverAccessToken(rejectedAccessToken: token)
  }
  #expect(session.state == .anonymous)
  #expect(session.showsSuspensionNotice == suspended)
}

@MainActor
@Test func suspendedSetSyncResumesAfterTheStudentSignsInAgain() async throws {
  let login = try AuthTestSupport.authResultData(role: .coachedStudent)
  let response = try MeetPRCodec.encoder.encode(
    CreateSetLogResponseDTO(id: UUID(), loggedAt: Date()))
  let server = SuspensionSetServer(login: login, receipt: response)
  let api = APIClient { request in await server.respond(to: request.url?.path) }
  let session = Session(auth: NetworkingAuthRepository(api: api), tokenStore: InMemoryTokenStore())
  session.bind(to: api)
  try await session.login(phone: "13800000001", password: "password123")
  let studentID = try await session.currentUser().id
  let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let storage = FileSetSyncStorage(directory: directory)
  let sender = SetSyncSender(logs: BackendStudentTrainingLogRepository(api: api, session: session))
  let queue = try SetSyncQueue(studentID: studentID, storage: storage, send: sender.send)
  let row = TodayWorkoutSetRowDraft(
    id: UUID(), planExerciseID: UUID(), exerciseID: UUID(), exerciseName: "Bench",
    isAccessory: false, prescribed: PrescribedSet(id: UUID(), setIndex: 0, reps: 5))
  try queue.enqueue(dayID: UUID(), trainingDate: Date(), draft: row)
  await queue.drain()
  queue.stop()
  let deadline = ContinuousClock.now + .seconds(1)
  while session.state != .anonymous && ContinuousClock.now < deadline {
    try await Task.sleep(for: .milliseconds(10))
  }
  #expect(session.showsSuspensionNotice)
  await server.restore()
  try await session.login(phone: "13800000001", password: "password123")
  let restored = try await SetSyncQueue(
    studentID: session.currentUser().id, storage: storage, send: sender.send)
  #expect(restored.pendingCount == 1)
  await restored.drain()
  #expect(restored.pendingCount == 0)
  #expect(await server.receivedSets == 1)
}

private actor SuspensionSetServer {
  let login: Data
  let receipt: Data
  var suspended = true
  var receivedSets = 0

  init(login: Data, receipt: Data) {
    self.login = login
    self.receipt = receipt
  }

  func restore() { suspended = false }

  func respond(to path: String?) -> APIResponse {
    if path == Endpoint.authLogin.path { return APIResponse(data: login, statusCode: 200) }
    guard path == "/sets/log" else { return APIResponse(data: Data(), statusCode: 404) }
    if suspended {
      return APIResponse(data: Data(#"{"error":"ACCOUNT_SUSPENDED"}"#.utf8), statusCode: 401)
    }
    receivedSets += 1
    return APIResponse(data: receipt, statusCode: 201)
  }
}

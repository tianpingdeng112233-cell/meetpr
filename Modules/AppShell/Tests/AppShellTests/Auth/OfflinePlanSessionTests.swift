import CoreModels
import Foundation
import Networking
import Testing

@testable import AppShell
@testable import StudentKit

@MainActor
struct OfflinePlanSessionTests {
  @Test(arguments: [
    URLError.Code.timedOut, .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff,
  ])
  func offlineBootstrapRetainsBothTokensAndBothRequestPathsKeepTheCode(code: URLError.Code)
    async throws
  {
    let user = AuthTestSupport.user(role: .coachedStudent)
    let api = APIClient { request in
      if request.url?.path == Endpoint.authRefresh.path { throw URLError(code) }
      return APIResponse(data: Data(), statusCode: 401)
    }
    let store = InMemoryTokenStore(access: expired, refresh: "refresh", user: user)
    let session = Session(auth: NetworkingAuthRepository(api: api), tokenStore: store)
    session.bind(to: api)
    await session.bootstrap()
    #expect(session.state == .authenticated(user))
    #expect(await store.accessToken() == expired)
    #expect(await store.refreshToken() == "refresh")
    await #expect(throws: URLError(code)) { try await session.accessToken() }
    await #expect(throws: URLError(code)) {
      try await api.allStudentSetLogs(
        studentID: user.id, from: "2026-10-01", endDate: "2026-10-02", accessToken: expired)
    }
    #expect(session.state == .authenticated(user))
  }

  @Test func cancelledTokenCallerCannotUnlockOfflineTraining() async throws {
    let api = APIClient { _ in throw URLError(.timedOut) }
    let user = AuthTestSupport.user(role: .coachedStudent)
    let session = await reopenedSession(api: api, user: user)
    let caller = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await session.accessToken()
    }
    await #expect(throws: CancellationError.self) { try await caller.value }
    #expect(session.state == .authenticated(user))
  }

  @Test(
    arguments: [
      401, 403, 429, 500, 200, 0, URLError.cancelled.rawValue,
      URLError.secureConnectionFailed.rawValue,
    ], [false, true])
  func nonTransportRefreshFailuresNeverUnlockCachedRows(status: Int, after401: Bool) async throws {
    let user = AuthTestSupport.user(role: .coachedStudent)
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let day = AuthTestSupport.createdAt
    let cache = TrainingLogCache(directory: directory)
    try await cache.save(
      logs: [], studentID: user.id, from: WireFormatting.dateOnlyString(from: day),
      endDate: WireFormatting.exclusiveEndDateOnlyString(closedUpperBound: day))
    let api = APIClient { request in
      if request.url?.path != Endpoint.authRefresh.path {
        return APIResponse(data: Data(), statusCode: 401)
      }
      if status == 0 { throw APIError.invalidResponse }
      if status == URLError.cancelled.rawValue { throw URLError(.cancelled) }
      if status == URLError.secureConnectionFailed.rawValue {
        throw URLError(.secureConnectionFailed)
      }
      let data: Data =
        switch status {
        case 401: Data(#"{"error":"AUTH_INVALID_REFRESH"}"#.utf8)
        case 429: Data(#"{"error":"RATE_LIMITED"}"#.utf8)
        default: Data()
        }
      return APIResponse(data: data, statusCode: status)
    }
    let session = await reopenedSession(api: api, user: user, access: after401 ? "opaque" : expired)
    let logs = BackendStudentTrainingLogRepository(api: api, session: session, cache: cache)
    await #expect {
      try await logs.fetchAllLogs(studentID: user.id, in: day...day)
    } throws: { error in
      if status == 401 { return error as? SessionStateReaderError == .missingAccessToken }
      return error is AuthRepositoryError
    }
    #expect(session.state == (status == 401 ? .anonymous : .authenticated(user)))
  }

  @Test func expiredTokenRefreshTimeoutKeepsTheCachedWorkout() async throws {
    let user = AuthTestSupport.user(role: .coachedStudent)
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let day = AuthTestSupport.createdAt
    let cache = TrainingLogCache(directory: directory)
    let log = StudentSetLog(
      id: UUID(), studentID: user.id, planExerciseID: UUID(), setIndex: 0, loggedAt: day,
      weightKg: 80, reps: 5, completed: true)
    try await cache.save(
      logs: [log], studentID: user.id, from: WireFormatting.dateOnlyString(from: day),
      endDate: WireFormatting.exclusiveEndDateOnlyString(closedUpperBound: day))
    let api = APIClient { request in
      #expect(request.url?.path == Endpoint.authRefresh.path)
      throw URLError(.timedOut)
    }
    let session = await reopenedSession(api: api, user: user)
    try #require(session.state == .authenticated(user))
    let logs = BackendStudentTrainingLogRepository(api: api, session: session, cache: cache)
    let result = try await logs.fetchAllLogs(studentID: user.id, in: day...day)
    #expect(result.planned == [log])
    #expect(!result.isAuthoritative && !result.isCompleteLedger)
    await session.logout()
    await #expect(throws: SessionStateReaderError.missingAccessToken) {
      try await logs.fetchAllLogs(studentID: user.id, in: day...day)
    }
  }

  private var expired: String {
    let payload = Data(#"{"exp":1}"#.utf8).base64EncodedString()
    return "e30.\(payload).sig"
  }

  private func reopenedSession(api: APIClient, user: User, access: String? = nil) async -> Session {
    let store = InMemoryTokenStore(access: access ?? expired, refresh: "refresh", user: user)
    let session = Session(auth: NetworkingAuthRepository(api: api), tokenStore: store)
    session.bind(to: api)
    await session.bootstrap()
    return session
  }
}

extension OfflinePlanSessionTests {
  @Test(arguments: [URLError.Code.notConnectedToInternet, .dataNotAllowed])
  func expiredOfflineLaunchRestoresBindingPlanAndCompletedSet(code: URLError.Code) async throws {
    let visit = OfflineTrainingVisit()
    defer { visit.cleanUp() }
    try await visit.seedCache()
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let accepted = BindRequest(
      id: UUID(), studentId: visit.user.id, coachId: UUID(), status: .accepted,
      submittedAt: visit.now, expiredAt: visit.now.addingTimeInterval(86_400))
    let stash = UserDefaultsPendingBindCodeStore(suiteName: suite)
    let online = BindGateViewModel(
      studentId: visit.user.id,
      bind: InMemoryBindRepository(studentId: visit.user.id, seed: accepted),
      stash: stash, isOnboardingComplete: { true }, firstRunDefaults: defaults,
      hasCachedTraining: { true })
    await online.load()
    try #require(online.state == .bound(accepted))
    let api = APIClient { _ in throw URLError(code) }
    let session = await reopenedSession(api: api, user: visit.user)
    let gate = BindGateViewModel(
      studentId: visit.user.id, bind: BackendBindRepository(api: api, session: session),
      stash: stash, isOnboardingComplete: { true }, firstRunDefaults: defaults,
      hasCachedTraining: {
        await StudentPlanCache(directory: visit.directory).loadPlan(studentID: visit.user.id) != nil
      })
    await gate.load()
    #expect(gate.state == .bound(accepted))
    let (model, _) = try await visit.open(api: api, session: session)
    #expect(session.state == .authenticated(visit.user))
    #expect(model.displayedPlan?.cycleID == visit.plan.cycleID)
    #expect(model.currentDrafts?.filter(\.completed).map(\.loggedSetID) == [visit.setID])
  }

  @Test func offlineCheckSurvivesRelaunchAndSyncsOnceAfterRotation() async throws {
    let visit = OfflineTrainingVisit()
    defer { visit.cleanUp() }
    try await visit.seedCache()
    let server = OfflineSetServer()
    let api = APIClient { try await server.respond(to: $0) }
    let session = await reopenedSession(api: api, user: visit.user)
    let (model, queue) = try await visit.open(api: api, session: session)
    try #require(await model.commitSet(rowIndex: 1))
    await queue.drain()
    #expect(queue.isOffline && queue.pendingCount == 1)
    queue.stop()

    let reopened = await reopenedSession(api: api, user: visit.user)
    let (restored, pending) = try await visit.open(api: api, session: reopened)
    #expect(restored.currentDay?.id == visit.plan.days[0].id)
    #expect(restored.currentDrafts?.filter(\.completed).count == 2)
    #expect(restored.currentDrafts?.first?.loggedSetID == visit.setID)
    #expect(pending.pendingCount == 1)
    await server.reconnect()
    await pending.drain()
    await pending.drain()
    #expect(pending.pendingCount == 0)
    #expect(await server.rotations == 1)
    #expect(await server.writes == 1)
    #expect(await reopened.tokenStore.refreshToken() == "new-refresh-token")
  }
}

private struct OfflineTrainingVisit: Sendable {
  let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
  let user = AuthTestSupport.user(id: UUID(), role: .coachedStudent)
  let setID = UUID()
  let now = AuthTestSupport.createdAt
  let plan: StudentPlanView

  init() {
    let seed = StudentDemoSeed.makePlanView(today: now)
    let day = StudentPlanDay(id: UUID(), date: now, exercises: seed.days[0].exercises)
    plan = StudentPlanView(cycleID: UUID(), weekIndex: 1, startDate: now, days: [day])
  }

  func cleanUp() { try? FileManager.default.removeItem(at: directory) }

  @MainActor func seedCache() async throws {
    try await StudentPlanCache(directory: directory).save(plan: plan, studentID: user.id)
    let range = TodayWorkoutViewModel.planRange(for: plan, now: now)
    let row = StudentSetLog(
      id: setID, studentID: user.id, planExerciseID: plan.days[0].exercises[0].id,
      setIndex: 0, loggedAt: now, weightKg: 80, reps: 5, completed: true)
    try await TrainingLogCache(directory: directory).save(
      logs: [row], studentID: user.id, from: WireFormatting.dateOnlyString(from: range.lowerBound),
      endDate: WireFormatting.exclusiveEndDateOnlyString(closedUpperBound: range.upperBound))
  }

  @MainActor func open(api: APIClient, session: Session) async throws
    -> (TodayWorkoutViewModel, SetSyncQueue)
  {
    let plans = BackendStudentPlanRepository(
      api: api, session: session, cache: StudentPlanCache(directory: directory),
      catalogCache: ExerciseCatalogCache(directory: directory))
    let logs = BackendStudentTrainingLogRepository(
      api: api, session: session, cache: TrainingLogCache(directory: directory))
    let queue = try SetSyncQueue(
      studentID: user.id, storage: FileSetSyncStorage(directory: directory),
      now: { now }, send: SetSyncSender(logs: logs).send)
    let model = TodayWorkoutViewModel(plans: plans, logs: logs, setSyncQueue: queue, now: { now })
    await model.load(dayID: nil, studentID: user.id)
    return (model, queue)
  }
}

private actor OfflineSetServer {
  private var offline = true
  private(set) var rotations = 0
  private(set) var writes = 0

  func reconnect() { offline = false }

  func respond(to request: URLRequest) throws -> APIResponse {
    guard !offline else { throw URLError(.timedOut) }
    if request.url?.path == Endpoint.authRefresh.path {
      rotations += 1
      return try APIResponse(data: AuthTestSupport.refreshData(), statusCode: 200)
    }
    guard request.url?.path == "/sets/log" else {
      return APIResponse(data: Data(), statusCode: 503)
    }
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer new-access-token")
    writes += 1
    let receipt = CreateSetLogResponseDTO(id: UUID(), loggedAt: AuthTestSupport.createdAt)
    return try APIResponse(data: MeetPRCodec.encoder.encode(receipt), statusCode: 201)
  }
}

import CoreModels
import Foundation
import Networking
import Testing

@testable import StudentKit

struct OfflineLedgerTests {
  private let fixture = AddedLogFixture(day: UUID(), exercise: UUID())
  private let start = "2026-10-01"
  private let end = "2026-11-01"
  private var range: ClosedRange<Date> {
    get throws {
      let first = try Date("2026-10-01T00:00:00Z", strategy: .iso8601)
      let last = try Date("2026-10-31T12:00:00Z", strategy: .iso8601)
      return first...last
    }
  }

  @Test func exactSnapshotWinsEvenWhenAnotherFileIsNewer() async throws {
    defer { cleanUp() }
    try await save(from: start, to: end, reps: 1)
    try await save(from: "1970-01-01", to: "2026-10-15", reps: 2)
    let result = try await fixture.repository(online: false).fetchAllLogs(
      studentID: fixture.student, in: range)
    #expect(result.planned.map(\.reps) == [1])
    #expect(!result.isAuthoritative && !result.isCompleteLedger)
  }

  @Test func noCacheOrOnlyUnsuitableFilesPropagatesTheNetworkError() async throws {
    defer { cleanUp() }
    let requested = try range
    let offline = fixture.repository(online: false)
    for seeded in [false, true] {
      if seeded {
        try await save(from: start, to: "2026-10-14", reps: 1)
        try await save(from: "2026-10-02", to: "2026-10-16", reps: 2)
        try await save(from: start, to: "2026-10-18", reps: 3, student: UUID())
      }
      await #expect(throws: URLError(.notConnectedToInternet)) {
        try await offline.fetchAllLogs(studentID: fixture.student, in: requested)
      }
    }
  }

  @Test(arguments: [429, 500, 200], [true, false])
  func serverOrDecodingErrorStillUsesExactFile(status: Int, exact: Bool) async throws {
    defer { cleanUp() }
    try await save(from: start, to: exact ? end : "2026-10-15", reps: 1)
    let repo = fixture.repository { _ in APIResponse(data: Data(), statusCode: status) }
    guard exact else {
      let requested = try range
      await #expect {
        try await repo.fetchAllLogs(studentID: fixture.student, in: requested)
      } throws: { error in
        status == 200 ? error is DecodingError : error as? APIError == .httpStatus(status, Data())
      }
      return
    }
    let result = try await repo.fetchAllLogs(studentID: fixture.student, in: range)
    #expect(result.planned.map(\.reps) == [1])
    #expect(!result.isAuthoritative && !result.isCompleteLedger)
  }

  @Test(arguments: [401, 403], [true, false])
  func httpResponseDoesNotUseExactOrOlderFiles(status: Int, exact: Bool) async throws {
    defer { cleanUp() }
    try await save(from: start, to: exact ? end : "2026-10-15", reps: 1)
    let requested = try range
    let repo = fixture.repository { _ in APIResponse(data: Data(), statusCode: status) }
    let expected = status == 401 ? APIError.authInvalid : APIError.httpStatus(status, Data())
    await #expect(throws: expected) {
      try await repo.fetchAllLogs(studentID: fixture.student, in: requested)
    }
    await #expect(throws: expected) {
      try await repo.fetchPlanLogs(studentID: fixture.student, in: requested)
    }
  }

  @Test(
    arguments: [
      URLError.Code.secureConnectionFailed, .dataNotAllowed, .internationalRoamingOff,
      .badServerResponse,
    ], [true, false])
  func transportFailureAfterRequestUsesExactFile(code: URLError.Code, exact: Bool) async throws {
    defer { cleanUp() }
    try await save(from: start, to: exact ? end : "2026-10-15", reps: 1)
    let repo = fixture.repository { _ in throw URLError(code) }
    guard exact else {
      let requested = try range
      await #expect(throws: URLError(code)) {
        try await repo.fetchAllLogs(studentID: fixture.student, in: requested)
      }
      return
    }
    let result = try await repo.fetchAllLogs(studentID: fixture.student, in: range)
    #expect(result.planned.map(\.reps) == [1])
    #expect(!result.isAuthoritative && !result.isCompleteLedger)
  }

  @Test func suspendedAccountCannotUseAnExactFile() async throws {
    defer { cleanUp() }
    try await save(from: start, to: end, reps: 1)
    let requested = try range
    let repo = fixture.repository { _ in
      APIResponse(data: Data(#"{"error":"ACCOUNT_SUSPENDED"}"#.utf8), statusCode: 401)
    }
    await #expect(throws: SessionStateReaderError.authenticationExpired) {
      try await repo.fetchAllLogs(studentID: fixture.student, in: requested)
    }
  }

  @Test func exactFileWithAnotherStudentsRowsIsRejected() async throws {
    defer { cleanUp() }
    let foreign = try await save(from: start, to: end, reps: 1, student: UUID())
    let exact = try await save(from: start, to: end, reps: 2)
    try Data(contentsOf: foreign).write(to: exact)
    let requested = try range
    let offline = fixture.repository(online: false)
    await #expect(throws: URLError(.notConnectedToInternet)) {
      try await offline.fetchAllLogs(studentID: fixture.student, in: requested)
    }
    let server = fixture.repository { _ in APIResponse(data: Data(), statusCode: 500) }
    await #expect(throws: APIError.httpStatus(500, Data())) {
      try await server.fetchAllLogs(studentID: fixture.student, in: requested)
    }
  }

  @Test(arguments: [true, false])
  func identityChangedDuringOfflineRead(loggedOut: Bool) async throws {
    defer { cleanUp() }
    try await save(from: start, to: end, reps: 1)
    let requested = try range
    let session = ChangingStudent(student: fixture.student)
    let api = APIClient { _ in
      await session.change(to: loggedOut ? nil : UUID())
      throw URLError(.timedOut)
    }
    let repo = BackendStudentTrainingLogRepository(
      api: api, session: session, cache: TrainingLogCache(directory: fixture.directory))
    let expected: SessionStateReaderError = loggedOut ? .missingCurrentUser : .authenticationExpired
    await #expect(throws: expected) {
      try await repo.fetchAllLogs(studentID: fixture.student, in: requested)
    }
  }

  @Test func cancellationIsNeverAnOfflineRead() async throws {
    defer { cleanUp() }
    try await save(from: start, to: end, reps: 1)
    let requested = try range
    for failure: any Error in [CancellationError(), URLError(.cancelled)] {
      let repo = fixture.repository { _ in throw failure }
      await #expect {
        try await repo.fetchAllLogs(studentID: fixture.student, in: requested)
      } throws: { $0.isTaskCancellation }
    }
    let repo = fixture.repository { _ in
      withUnsafeCurrentTask { $0?.cancel() }
      throw URLError(.timedOut)
    }
    let task = Task { try await repo.fetchAllLogs(studentID: fixture.student, in: requested) }
    await #expect(throws: CancellationError.self) { try await task.value }
  }

  private func cleanUp() { try? FileManager.default.removeItem(at: fixture.directory) }

  @discardableResult
  private func save(from: String, to end: String, reps: Int, student: UUID? = nil) async throws
    -> URL
  {
    let owner = student ?? fixture.student
    let log = StudentSetLog(
      id: UUID(), studentID: owner, planExerciseID: fixture.exercise, setIndex: 0,
      loggedAt: try Date("2026-10-12T11:00:00Z", strategy: .iso8601),
      weightKg: 80, reps: reps, completed: true)
    try await TrainingLogCache(directory: fixture.directory).save(
      logs: [log], studentID: owner, from: from, endDate: end)
    let file = fixture.directory.appending(path: "student-\(owner)-sets-\(from)-\(end).json")
    try stamp(file, seconds: reps)
    return file
  }

  private func stamp(_ file: URL, seconds: Int) throws {
    let date = try Date("2026-10-14T23:59:00Z", strategy: .iso8601)
    try FileManager.default.setAttributes(
      [.modificationDate: date.addingTimeInterval(Double(seconds))], ofItemAtPath: file.path)
  }

  private actor ChangingStudent: SessionStateReader {
    var student: UUID?
    init(student: UUID) { self.student = student }
    func change(to student: UUID?) { self.student = student }
    func accessToken() async throws -> String { "test-token" }
    func currentUser() async throws -> User {
      try await AddedCacheSession(student: student).currentUser()
    }
  }
}

extension OfflineLedgerTests {
  @Test func planRejectsSuspensionServerErrorsAndCancellation() async throws {
    defer { cleanUp() }
    try await save(from: start, to: "2026-10-30", reps: 1)
    let requested = try range
    let suspended = fixture.repository { _ in
      APIResponse(data: Data(#"{"error":"ACCOUNT_SUSPENDED"}"#.utf8), statusCode: 401)
    }
    await #expect(throws: SessionStateReaderError.authenticationExpired) {
      try await suspended.fetchPlanLogs(studentID: fixture.student, in: requested)
    }
    let server = fixture.repository { _ in APIResponse(data: Data(), statusCode: 500) }
    await #expect(throws: APIError.httpStatus(500, Data())) {
      try await server.fetchPlanLogs(studentID: fixture.student, in: requested)
    }
    let cancelled = fixture.repository { _ in
      withUnsafeCurrentTask { $0?.cancel() }
      throw URLError(.timedOut)
    }
    let task = Task { try await cancelled.fetchPlanLogs(studentID: fixture.student, in: requested) }
    await #expect(throws: CancellationError.self) { try await task.value }
  }

  @Test func planRejectsSwitchedAccount() async throws {
    defer { cleanUp() }
    try await save(from: start, to: "2026-10-30", reps: 1)
    let requested = try range
    let session = ChangingStudent(student: fixture.student)
    let api = APIClient { _ in
      await session.change(to: UUID())
      throw URLError(.notConnectedToInternet)
    }
    let repo = BackendStudentTrainingLogRepository(
      api: api, session: session, cache: TrainingLogCache(directory: fixture.directory))
    await #expect(throws: SessionStateReaderError.authenticationExpired) {
      try await repo.fetchPlanLogs(studentID: fixture.student, in: requested)
    }
  }

  @Test func planChoosesGreatestEarlierEndAndKeepsLocalAdditions() async throws {
    defer { cleanUp() }
    try await save(from: start, to: "2026-10-28", reps: 1)
    try await save(from: start, to: "2026-10-20", reps: 2)
    try await save(from: start, to: "2026-11-02", reps: 3)
    let cache = TrainingLogCache(directory: fixture.directory)
    let added = StudentAddedSetLog(
      id: UUID(), studentID: fixture.student, planDayID: fixture.day, exerciseID: fixture.exercise,
      setIndex: 0, loggedAt: try range.upperBound, weightKg: 50, reps: 4, completed: true)
    await cache.upsertAddedLog(added)
    let offline = fixture.repository(online: false)
    let result = try await offline.fetchPlanLogs(studentID: fixture.student, in: range)
    #expect(result.planned.map(\.reps) == [1])
    #expect(result.added.map(\.id) == [added.id])
    #expect(!result.isAuthoritative && !result.isCompleteLedger)
    #expect(await cache.loadLogs(studentID: fixture.student, from: start, endDate: end) == nil)
    try await save(from: start, to: end, reps: 5)
    let exact = try await offline.fetchPlanLogs(studentID: fixture.student, in: range)
    #expect(exact.planned.map(\.reps) == [5])
  }

  @Test func planRejectsDifferentStartsOtherStudentsAndLaterEnds() async throws {
    defer { cleanUp() }
    let requested = try range
    let offline = fixture.repository(online: false)
    try await save(from: "2026-09-30", to: "2026-10-29", reps: 1)
    try await save(from: "2026-10-02", to: "2026-10-30", reps: 2)
    try await save(from: start, to: "2026-10-30", reps: 3, student: UUID())
    try await save(from: start, to: "2026-11-02", reps: 4)
    await #expect(throws: URLError(.notConnectedToInternet)) {
      try await offline.fetchPlanLogs(studentID: fixture.student, in: requested)
    }
  }

  @MainActor @Test func completionAndVideoRecoveryRequireExactPlanRange() async throws {
    defer { cleanUp() }
    let startDate = try Date("2026-10-02T12:00:00Z", strategy: .iso8601)
    let day = StudentPlanDay(id: fixture.day, date: startDate, exercises: [])
    let plan = StudentPlanView(cycleID: UUID(), weekIndex: 1, startDate: startDate, days: [day])
    let plans = InMemoryStudentPlanRepository(
      store: TestStudentPlanStore(seed: [fixture.student: plan]))
    try await save(from: start, to: "2026-10-15", reps: 1)
    let queue = try SetSyncQueue(studentID: fixture.student, storage: MemorySetSyncStorage()) {
      .planned($0.plannedLog)
    }
    queue.completionGate.recoveryLogs = fixture.repository(online: false)
    try queue.completionGate.request(dayID: day.id, finishLater: true)
    await #expect(throws: URLError(.notConnectedToInternet)) {
      try await queue.recoveredCompletion(dayID: day.id, plans: plans)
    }
    let harness = VideoUploadHarness()
    defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
    let video = VideoCompletionCoordinator(queue: queue, plans: plans, videos: harness.manager)
    await #expect(throws: URLError(.notConnectedToInternet)) {
      try await video.deferIfNeeded(dayID: day.id, trainingDate: startDate, startedAt: startDate)
    }
    #expect(queue.completionGate.pendingDays == [day.id])
  }

  @MainActor @Test func syncConversionRequiresExactLedger() async throws {
    defer { cleanUp() }
    try await save(from: "1970-01-01", to: "2026-10-15", reps: 1)
    let logs = fixture.repository { request in
      guard request.httpMethod == "POST" else { throw URLError(.notConnectedToInternet) }
      let data = Data(#"{"error":"SETS_PLAN_EXERCISE_NOT_PUBLISHED"}"#.utf8)
      return APIResponse(data: data, statusCode: 400)
    }
    let sender = SetSyncSender(logs: logs, plans: SetSyncPlanFixture(dayID: fixture.day))
    let record = PendingSetRecord(
      id: UUID(), studentID: fixture.student, dayID: fixture.day,
      trainingDate: try range.lowerBound,
      draft: SetSyncQueueTests.draft(), recordedAt: try range.lowerBound, loggedDate: start)
    await #expect(throws: URLError(.notConnectedToInternet)) { try await sender.send(record) }
  }

  @MainActor @Test func migrationRequiresExactLedger() async throws {
    defer { cleanUp() }
    try await save(from: "1970-01-01", to: "2026-10-15", reps: 1)
    let migration = E1RMDeadliftSixMigration(
      logs: fixture.repository(online: false),
      onboarding: InMemoryOnboardingRepository(studentId: fixture.student),
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [:])),
      e1rm: LocalE1RMRepository(directory: fixture.directory),
      marker: UserDefaultsE1RMMigrationStore(version: UUID().uuidString))
    await #expect(throws: URLError(.notConnectedToInternet)) {
      try await migration.runIfNeeded(studentID: fixture.student)
    }
  }

  @MainActor @Test func exportDoesNotUseShorterSnapshot() async throws {
    defer { cleanUp() }
    try await save(from: "2000-01-01", to: "2026-10-31", reps: 1)
    let now = try range.upperBound
    let model = ExportDataViewModel(
      logs: fixture.repository(online: false),
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [:])), now: { now })
    defer { model.discardExport() }
    await model.export(studentID: fixture.student)
    guard case .failed = model.state else {
      Issue.record("Export must fail without an exact ledger")
      return
    }
  }
}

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

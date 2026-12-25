import CoreModels
import Foundation
import Networking
import Testing

@testable import StudentKit

@Test func overlappingAddedSnapshotsReplaceOnlyTheirLoggedDays() async throws {
  let fixture = AddedLogFixture(day: UUID(), exercise: UUID())
  defer { try? FileManager.default.removeItem(at: fixture.directory) }
  let noon = try Date("2026-10-14T12:00:00Z", strategy: .iso8601)
  let day = noon...noon
  let before = UUID()
  let after = UUID()
  let undated = UUID()
  func row(_ id: UUID, _ date: String?) -> String {
    let dateField = date.map { #""logged_date":"\#($0)","# } ?? ""
    return """
      {"id":"\(id)","student_id":"\(fixture.student)","exercise_id":"\(fixture.exercise)",
      "adhoc":true,"set_index":0,"reps":5,"completed":true,\(dateField)
      "logged_at":"2026-10-14T10:00:00Z"}
      """
  }
  let rows = [
    row(before, "2026-10-13"), row(fixture.setID, "2026-10-14"),
    row(undated, nil), row(after, "2026-10-15"),
  ]
  let json = #"{"logs":[\#(rows.joined(separator: ","))]}"#
  let broad = fixture.repository { _ in APIResponse(data: Data(json.utf8), statusCode: 200) }
  let empty = fixture.repository { _ in
    APIResponse(data: Data(#"{"logs":[]}"#.utf8), statusCode: 200)
  }
  // Prime both planned ranges. A wider response must also update the one-day view.
  _ = try await empty.fetchAllLogs(studentID: fixture.student, in: day)
  _ = try await broad.fetchAllLogs(studentID: fixture.student, in: fixture.range)
  let singleDay = try await fixture.repository(online: false).fetchAllLogs(
    studentID: fixture.student, in: day)
  #expect(singleDay.added.map(\.id) == [fixture.setID, undated])

  // Another device removed both Oct 14 rows. Oct 15 is the exclusive end.
  let refreshed = try await empty.fetchAllLogs(studentID: fixture.student, in: day)
  try #require(refreshed.isAuthoritative && refreshed.added.isEmpty)
  let reopened = try await fixture.repository(online: false).fetchAllLogs(
    studentID: fixture.student, in: fixture.range)
  #expect(reopened.added.map(\.id) == [before, after])
  #expect(!reopened.isAuthoritative)
}

@Test func concurrentAddedWritesSurviveRestart() async throws {
  let fixture = AddedLogFixture(day: UUID(), exercise: UUID())
  defer { try? FileManager.default.removeItem(at: fixture.directory) }
  let cache = TrainingLogCache(directory: fixture.directory)
  let other = UUID()
  let date = try Date("2026-10-14T12:00:00Z", strategy: .iso8601)
  let api = APIClient(transport: { request in
    guard request.httpMethod == "POST" else { throw URLError(.notConnectedToInternet) }
    let response = CreateSetLogResponseDTO(id: UUID(), loggedAt: date)
    return APIResponse(data: try MeetPRCodec.encoder.encode(response), statusCode: 200)
  })
  let saved = try await withThrowingTaskGroup(of: StudentAddedSetLog.self) { group in
    for index in 0..<6 {
      let student = index == 0 ? other : fixture.student
      let repository = BackendStudentTrainingLogRepository(
        api: api, session: AddedCacheSession(student: student), cache: cache)
      group.addTask {
        try await repository.recordAddedSet(
          StudentAddedSetLog(
            id: UUID(), studentID: student, planDayID: fixture.day, exerciseID: fixture.exercise,
            setIndex: index, loggedAt: date, weightKg: 60, reps: 6, completed: true))
      }
    }
    var rows: [StudentAddedSetLog] = []
    for try await row in group { rows.append(row) }
    return rows
  }
  for student in [fixture.student, other] {
    let reopened = BackendStudentTrainingLogRepository(
      api: api, session: AddedCacheSession(student: student),
      cache: TrainingLogCache(directory: fixture.directory))
    // Added rows alone must not open a day whose planned records are unknown.
    await #expect(throws: URLError.self) {
      try await reopened.fetchAllLogs(studentID: student, in: fixture.range)
    }
    try await cache.save(
      logs: [], studentID: student,
      from: WireFormatting.dateOnlyString(from: fixture.range.lowerBound),
      endDate: WireFormatting.exclusiveEndDateOnlyString(
        closedUpperBound: fixture.range.upperBound))
    let result = try await reopened.fetchAllLogs(studentID: student, in: fixture.range)
    #expect(Set(result.added) == Set(saved.filter { $0.studentID == student }))
    #expect(!result.isAuthoritative)
  }
}

@Test(arguments: [false, true])
func accountSwitchDuringFetchCannotReturnPreviousStudentLogs(online: Bool) async throws {
  let fixture = AddedLogFixture(day: UUID(), exercise: UUID())
  defer { try? FileManager.default.removeItem(at: fixture.directory) }
  _ = try await fixture.repository(online: true).fetchAllLogs(
    studentID: fixture.student, in: fixture.range)
  let session = SwitchingStudentSession(student: fixture.student)
  let api = APIClient(transport: { _ in
    await session.switchAccount()
    guard online else { throw URLError(.notConnectedToInternet) }
    return fixture.response()
  })
  let repository = BackendStudentTrainingLogRepository(
    api: api, session: session, cache: TrainingLogCache(directory: fixture.directory))
  await #expect(throws: SessionStateReaderError.authenticationExpired) {
    try await repository.fetchAllLogs(studentID: fixture.student, in: fixture.range)
  }
}

private actor SwitchingStudentSession: SessionStateReader {
  var student: UUID
  init(student: UUID) { self.student = student }
  func switchAccount() { student = UUID() }
  func accessToken() async throws -> String { "test-token" }
  func currentUser() async throws -> User {
    try await AddedCacheSession(student: student).currentUser()
  }
}

@Test func damagedAddedFileIsRebuiltByTheNextFetch() async throws {
  let fixture = AddedLogFixture(day: UUID(), exercise: UUID())
  defer { try? FileManager.default.removeItem(at: fixture.directory) }
  try FileManager.default.createDirectory(at: fixture.directory, withIntermediateDirectories: true)
  let file = fixture.directory.appending(path: "student-\(fixture.student)-added-sets.json")
  try Data("{".utf8).write(to: file)
  let online = try await fixture.repository(online: true).fetchAllLogs(
    studentID: fixture.student, in: fixture.range)
  #expect(online.isAuthoritative)
  let reopened = try await fixture.repository(online: false).fetchAllLogs(
    studentID: fixture.student, in: fixture.range)
  #expect(reopened.added.map(\.id) == [fixture.setID])
}

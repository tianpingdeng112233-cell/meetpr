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
  func row(_ id: UUID, _ date: String?, index: Int = 0) -> String {
    let dateField = date.map { #""logged_date":"\#($0)","# } ?? ""
    return """
      {"id":"\(id)","student_id":"\(fixture.student)","exercise_id":"\(fixture.exercise)",
      "adhoc":true,"set_index":\(index),"reps":5,"completed":true,\(dateField)
      "logged_at":"2026-10-14T10:00:00Z"}
      """
  }
  let rows = [
    row(before, "2026-10-13"), row(fixture.setID, "2026-10-14"),
    row(undated, nil, index: 1), row(after, "2026-10-15"),
  ]
  let json = #"{"logs":[\#(rows.joined(separator: ","))]}"#
  let cache = TrainingLogCache(directory: fixture.directory)
  let broad = fixture.repository(cache: cache) { _ in
    APIResponse(data: Data(json.utf8), statusCode: 200)
  }
  let empty = fixture.repository(cache: cache) { _ in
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
  try Data("{".utf8).write(to: fixture.addedFile)
  let online = try await fixture.repository(online: true).fetchAllLogs(
    studentID: fixture.student, in: fixture.range)
  #expect(online.isAuthoritative)
  let reopened = try await fixture.repository(online: false).fetchAllLogs(
    studentID: fixture.student, in: fixture.range)
  #expect(reopened.added.map(\.id) == [fixture.setID])
}

@Test func offlineAddedReadPropagatesIOFailureWithoutDeletingFile() async throws {
  let fixture = AddedLogFixture(day: UUID(), exercise: UUID())
  defer { try? FileManager.default.removeItem(at: fixture.directory) }
  try FileManager.default.createDirectory(at: fixture.addedFile, withIntermediateDirectories: true)
  let cache = TrainingLogCache(directory: fixture.directory)
  try await cache.save(
    logs: [], studentID: fixture.student, from: "1970-01-01", endDate: "2027-01-16")
  await #expect(throws: CocoaError.self) { try await fixture.offlineLogs(cache) }
  #expect(FileManager.default.fileExists(atPath: fixture.addedFile.path))
}

extension AddedLogFixture {
  fileprivate var addedFile: URL { directory.appending(path: "student-\(student)-added-sets.json") }

  fileprivate func blockAddedWrites() throws {
    try FileManager.default.moveItem(at: addedFile, to: directory.appending(path: "backup"))
    try FileManager.default.createDirectory(at: addedFile, withIntermediateDirectories: false)
  }

  fileprivate func offlineLogs(_ cache: TrainingLogCache) async throws -> StudentWorkoutLogs {
    let offline = repository(cache: cache) { _ in throw URLError(.notConnectedToInternet) }
    return try await offline.fetchAllLogs(studentID: student, in: range)
  }
}

@Test func failedAddedWriteKeepsLatestEmptySnapshotOfflineInProcess() async throws {
  let fixture = AddedLogFixture(day: UUID(), exercise: UUID())
  defer { try? FileManager.default.removeItem(at: fixture.directory) }
  let cache = TrainingLogCache(directory: fixture.directory)
  let seed = fixture.repository(cache: cache) { _ in fixture.response() }
  _ = try await seed.fetchAllLogs(studentID: fixture.student, in: fixture.range)
  try fixture.blockAddedWrites()
  let empty = fixture.repository(cache: cache) { _ in
    APIResponse(data: Data(#"{"logs":[]}"#.utf8), statusCode: 200)
  }
  let result = try await empty.fetchAllLogs(studentID: fixture.student, in: fixture.range)
  #expect(result.added.isEmpty && result.isAuthoritative)
  try FileManager.default.removeItem(at: fixture.addedFile)
  try FileManager.default.moveItem(
    at: fixture.directory.appending(path: "backup"), to: fixture.addedFile)
  #expect(try await fixture.offlineLogs(cache).added.isEmpty)
}

@Test func setsFetchedWhileTheFileIsUnreadableAreRemembered() async throws {
  let fixture = AddedLogFixture(day: UUID(), exercise: UUID())
  defer { try? FileManager.default.removeItem(at: fixture.directory) }
  try FileManager.default.createDirectory(at: fixture.addedFile, withIntermediateDirectories: true)
  let cache = TrainingLogCache(directory: fixture.directory)
  let online = fixture.repository(cache: cache) { _ in fixture.response() }
  let fetched = try await online.fetchAllLogs(studentID: fixture.student, in: fixture.range)
  await #expect(throws: CocoaError.self) { try await fixture.offlineLogs(cache) }
  // Once the file can be read again, its older rows must not hide what was fetched.
  try FileManager.default.removeItem(at: fixture.addedFile)
  #expect(try await fixture.offlineLogs(cache).added == fetched.added)
}

@Test(arguments: [true, false], [true, false])
func theLaterRequestWinsInAnyArrivalOrder(readable: Bool, inOrder: Bool) async throws {
  let fixture = AddedLogFixture(day: UUID(), exercise: UUID())
  defer { try? FileManager.default.removeItem(at: fixture.directory) }
  if !readable {
    try FileManager.default.createDirectory(
      at: fixture.addedFile, withIntermediateDirectories: true)
  }
  let cache = TrainingLogCache(directory: fixture.directory)
  let days = "2026-10-14"..<"2026-10-15"
  func row(reps: Int) throws -> StudentAddedSetLog {
    StudentAddedSetLog(
      id: fixture.setID, studentID: fixture.student, planDayID: fixture.day,
      exerciseID: fixture.exercise, setIndex: 0,
      loggedAt: try Date("2026-10-14T12:00:00Z", strategy: .iso8601), loggedDate: "2026-10-14",
      weightKg: 60, reps: reps, completed: true)
  }
  let first = await cache.beginAddedSnapshot()
  let second = await cache.beginAddedSnapshot()
  let responses = [(first, 5), (second, 8)]
  for (started, reps) in inOrder ? responses : responses.reversed() {
    _ = try await cache.saveAddedLogs(
      [row(reps: reps)], studentID: fixture.student, days: days, started: started)
  }
  if !readable { try FileManager.default.removeItem(at: fixture.addedFile) }
  #expect(try await cache.loadAddedLogs(studentID: fixture.student, days: days).map(\.reps) == [8])
}

@Test func confirmedDeletionSurvivesAddedWriteFailureAndStaysDeletedOffline() async throws {
  let fixture = AddedLogFixture(day: UUID(), exercise: UUID())
  defer { try? FileManager.default.removeItem(at: fixture.directory) }
  let cache = TrainingLogCache(directory: fixture.directory)
  let repository = fixture.repository(cache: cache) { request in
    request.httpMethod == "DELETE" ? APIResponse(data: Data(), statusCode: 204) : fixture.response()
  }
  _ = try await repository.fetchAllLogs(studentID: fixture.student, in: fixture.range)
  try fixture.blockAddedWrites()
  try await repository.deleteAddedSet(id: fixture.setID, studentID: fixture.student)
  #expect(try await fixture.offlineLogs(cache).added.isEmpty)
}

@Test func lateAddedSnapshotCannotEraseNewRowsOrOverwriteNewerValues() async throws {
  let fixture = AddedLogFixture(day: UUID(), exercise: UUID())
  defer { try? FileManager.default.removeItem(at: fixture.directory) }
  let cache = TrainingLogCache(directory: fixture.directory)
  let (started, signal) = AsyncStream<Void>.makeStream()
  let (resume, release) = AsyncStream<Void>.makeStream()
  let queue = fixture.repository(cache: cache) { _ in
    signal.finish()
    for await _ in resume {}
    return fixture.response()
  }
  async let pending = queue.fetchAllLogs(studentID: fixture.student, in: fixture.range)
  for await _ in started {}
  let foreground = fixture.repository(cache: cache) { _ in fixture.response(also: UUID(), reps: 8) }
  let latest: StudentWorkoutLogs
  do {
    defer { release.finish() }
    latest = try await foreground.fetchAllLogs(studentID: fixture.student, in: fixture.range)
  }
  try #require(latest.added.map(\.reps) == [8, 8])
  let late = try await pending
  #expect(late.added == latest.added)
  #expect(try await fixture.offlineLogs(cache).added == latest.added)
  let reopened = try await fixture.repository(online: false).fetchAllLogs(
    studentID: fixture.student, in: fixture.range)
  #expect(reopened.added == latest.added)
}

@Test func newServerIDReplacesSameAddedSetByExerciseUTCDayAndIndex() async throws {
  let fixture = AddedLogFixture(day: UUID(), exercise: UUID())
  defer { try? FileManager.default.removeItem(at: fixture.directory) }
  let kept = UUID()
  let seed = fixture.repository { _ in fixture.response(also: kept) }
  let initial = try await seed.fetchAllLogs(studentID: fixture.student, in: fixture.range)
  let original = try #require(initial.added.first)
  let newID = UUID()
  let repository = fixture.repository { _ in
    let response = CreateSetLogResponseDTO(id: newID, loggedAt: original.loggedAt)
    return APIResponse(data: try MeetPRCodec.encoder.encode(response), statusCode: 200)
  }
  let saved = try await repository.recordAddedSet(
    StudentAddedSetLog(
      id: original.id, studentID: fixture.student, exerciseID: fixture.exercise,
      setIndex: 0, loggedAt: original.loggedAt, weightKg: 65, reps: 7, completed: true))
  #expect(saved.id == newID)
  let reopened = try await fixture.repository(online: false).fetchAllLogs(
    studentID: fixture.student, in: fixture.range)
  #expect(reopened.added.count == 2)
  #expect(Set(reopened.added.map(\.id)) == [kept, newID])
}

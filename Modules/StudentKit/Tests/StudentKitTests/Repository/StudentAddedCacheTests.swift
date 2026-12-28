import CoreModels
import Foundation
import Networking
import RepositoryContracts
import Testing

@testable import StudentKit

@Test func cachedAddedLedgerCannotAuthorizeDerivedDeletionRepair() async throws {
  let studentID = UUID()
  let directory = URL.temporaryDirectory.appending(path: "spec092-cache-\(UUID())")
  defer { try? FileManager.default.removeItem(at: directory) }
  let cache = TrainingLogCache(directory: directory)
  let range = Date(timeIntervalSince1970: 0)...Date(timeIntervalSince1970: 1_700_000_000)
  try await cache.save(
    logs: [], studentID: studentID,
    from: WireFormatting.dateOnlyString(from: range.lowerBound),
    endDate: WireFormatting.exclusiveEndDateOnlyString(closedUpperBound: range.upperBound))
  let repository = BackendStudentTrainingLogRepository(
    api: APIClient(transport: { _ in throw URLError(.notConnectedToInternet) }),
    session: AddedCacheSession(student: studentID), cache: cache)
  let cached = try await repository.fetchAllLogs(studentID: studentID, in: range)
  #expect(!cached.isAuthoritative)
  #expect(!cached.isCompleteLedger)
}

struct AddedCacheSession: SessionStateReader {
  var student: UUID?
  func accessToken() async throws -> String { "test-token" }
  func currentUser() async throws -> User {
    guard let student else { throw SessionStateReaderError.missingCurrentUser }
    return User(
      id: student, phone: "", unitSystem: .metric, role: .coachedStudent, createdAt: .now,
      updatedAt: .now)
  }
}

@MainActor
@Test(arguments: [204, 409])
func confirmedDeletionCleansOnlyItsDeliveredClipAfterBackendSuccess(status: Int) async throws {
  let day = UUID()
  let student = UUID()
  let setID = UUID()
  let videoID = UUID()
  var draft = SetSyncQueueTests.draft()
  draft.isExtra = true
  draft.loggedSetID = setID
  let harness = VideoUploadHarness()
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  let attachment = VideoAttachment(
    id: UUID(), setLogID: setID, studentID: student, remoteAttachmentID: videoID,
    status: .uploaded, contentType: "video/mp4", durationSeconds: 2, sizeBytes: 100,
    recordedAt: .now)
  try await harness.repository.save(attachment)
  let localFile = await harness.manager.fileURL(for: attachment)
  try Data([1, 2, 3]).write(to: localFile)
  let other = VideoAttachment(
    id: UUID(), setLogID: UUID(), studentID: student, remoteAttachmentID: UUID(),
    status: .uploaded, contentType: "video/mp4", durationSeconds: 3, sizeBytes: 100,
    recordedAt: .now)
  try await harness.repository.save(other)
  let api = APIClient(transport: { request in
    #expect(request.url?.path.hasSuffix("/sets/\(setID)") == true)
    #expect(request.url?.query == "videoId=\(videoID)")
    return APIResponse(data: Data(#"{"error":"SET_HAS_COACH_FEEDBACK"}"#.utf8), statusCode: status)
  })
  let logs = BackendStudentTrainingLogRepository(
    api: api, session: AddedCacheSession(student: student),
    cache: TrainingLogCache(directory: harness.filesDirectory))
  let sender = SetSyncSender(logs: logs, videos: harness.manager)
  let queue = try SetSyncQueue(
    studentID: student, storage: MemorySetSyncStorage(), send: sender.send)
  var refusal: String?
  queue.onVideoRemovalRefused = { _, message in
    refusal = message
    return true
  }
  try queue.enqueue(
    dayID: day, trainingDate: .now, draft: draft, deleting: true, confirmedVideoID: videoID)
  await queue.drain()
  #expect(queue.pendingCount == 0)
  #expect(queue.overlay(dayID: day, drafts: [draft]).isEmpty == (status == 204))
  #expect((try await harness.repository.fetch(id: attachment.id) == nil) == (status == 204))
  #expect(FileManager.default.fileExists(atPath: localFile.path) == (status == 409))
  #expect(try await harness.repository.fetch(id: other.id) != nil)
  #expect(refusal == (status == 409 ? StudentStrings.localized(.addedRated) : nil))
}

@Test(arguments: [false, true])
func confirmedDeletionEvictsTheSetAcrossCachedDateRangesAndColdStart(
  addedFileBlocked: Bool
) async throws {
  let dir = URL.temporaryDirectory.appending(path: "extra-set-cache-\(UUID())")
  defer { try? FileManager.default.removeItem(at: dir) }
  let cache = TrainingLogCache(directory: dir)
  let student = UUID()
  let set = StudentSetLog(
    id: UUID(), studentID: student, planExerciseID: UUID(), setIndex: 4, loggedAt: .now,
    weightKg: 185, reps: 6, completed: true)
  let other = StudentSetLog(
    id: UUID(), studentID: student, planExerciseID: set.planExerciseID, setIndex: 3, loggedAt: .now,
    weightKg: 185, reps: 6, completed: true)
  let starts = ["2026-11-01", "2026-11-28"]
  for from in starts {
    try await cache.save(logs: [other, set], studentID: student, from: from, endDate: "2026-12-01")
  }
  let repository = BackendStudentTrainingLogRepository(
    api: APIClient(transport: { _ in APIResponse(data: Data(), statusCode: 204) }),
    session: AddedCacheSession(student: student), cache: cache)
  if addedFileBlocked {
    let blocked = dir.appending(path: "student-\(student)-added-sets.json")
    try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
  }
  try await repository.deleteAddedSet(id: set.id, studentID: student, videoID: UUID())
  // A response from before the delete can finish writing after the 204.
  try await cache.save(
    logs: [other, set], studentID: student, from: starts[0], endDate: "2026-12-01")
  let reopened = TrainingLogCache(directory: dir)
  for from in starts {
    #expect(
      await reopened.loadLogs(studentID: student, from: from, endDate: "2026-12-01")?.map(\.id) == [
        other.id
      ])
  }
}

@Test(arguments: [false, true])
func confirmedRemovalFromAPreviousAccountCannotConsumeAnOwnership404(withVideo: Bool) async {
  let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let repository = BackendStudentTrainingLogRepository(
    api: APIClient(transport: { _ in
      Issue.record("The previous account's deletion used the current account's token")
      return APIResponse(data: Data(#"{"error":"SET_NOT_FOUND"}"#.utf8), statusCode: 404)
    }), session: AddedCacheSession(student: UUID()), cache: TrainingLogCache(directory: directory))
  await #expect(throws: SessionStateReaderError.self) {
    try await repository.deleteAddedSet(
      id: UUID(), studentID: UUID(), videoID: withVideo ? UUID() : nil)
  }
}

@MainActor
@Test(arguments: [204, 409, 503])
func plainRemovalRetainsOnlyUnconfirmedWorkAfterRestart(status: Int) async throws {
  let student = UUID()
  let day = UUID()
  var row = SetSyncQueueTests.draft()
  row.isExtra = true
  row.loggedSetID = UUID()
  let storage = MemorySetSyncStorage()
  let api = APIClient(transport: { _ in
    APIResponse(data: Data(#"{"error":"SET_HAS_COACH_FEEDBACK"}"#.utf8), statusCode: status)
  })
  let logs = BackendStudentTrainingLogRepository(
    api: api, session: AddedCacheSession(student: student))
  let sender = SetSyncSender(logs: logs)
  let queue = try SetSyncQueue(studentID: student, storage: storage, send: sender.send)
  try queue.enqueue(dayID: day, trainingDate: .now, draft: row, deleting: true)
  await queue.drain()
  queue.stop()
  let reopened = try SetSyncQueue(studentID: student, storage: storage, send: sender.send)
  #expect(reopened.pendingCount == (status == 503 ? 1 : 0))
  #expect(reopened.overlay(dayID: day, drafts: [row]).count == (status == 409 ? 1 : 0))
  var message: String?
  reopened.onVideoRemovalRefused = { _, reason in
    message = reason
    return true
  }
  reopened.presentVideoRemovalRefusal()
  #expect(message == (status == 409 ? StudentStrings.localized(.addedRated) : nil))
}

struct AddedLogFixture {
  let directory = URL.temporaryDirectory.appending(path: "added-logs-\(UUID())")
  let student = StudentDemoSeed.studentID
  let day: UUID
  let exercise: UUID
  let setID = UUID()
  let range = Date(timeIntervalSince1970: 0)...Date(timeIntervalSince1970: 1_800_000_000)

  func response(
    also otherID: UUID? = nil, plannedID: UUID? = nil, reps: Int = 5, numbered: Bool = false
  ) -> APIResponse {
    func row(_ id: UUID, index: Int) -> String {
      let fields =
        numbered
        ? #""plan_session_id":"\#(day)","plan_day_number":1,"plan_week_number":2,"# : ""
      return """
        {"id":"\(id)","student_id":"\(student)","plan_day_id":"\(day)",
        \(fields)"exercise_id":"\(exercise)","adhoc":true,"set_index":\(index),"weight_kg":"52.5",
        "reps":\(reps),"completed":true,"logged_at":"2026-10-14T10:00:00Z",
        "logged_date":"2026-10-14"}
        """
    }
    var rows = [row(setID, index: 0)]
    if let otherID { rows.append(row(otherID, index: 1)) }
    if let plannedID {
      rows.append(
        """
        {"id":"\(plannedID)","student_id":"\(student)","plan_exercise_id":"\(UUID())",
        "set_index":0,"reps":4,"completed":true,"logged_at":"2026-10-14T12:00:00Z"}
        """)
    }
    let json = #"{"logs":[\#(rows.joined(separator: ","))]}"#
    return APIResponse(data: Data(json.utf8), statusCode: 200)
  }

  func repository(online: Bool) -> BackendStudentTrainingLogRepository {
    repository { _ in
      guard online else { throw URLError(.notConnectedToInternet) }
      return response()
    }
  }

  func repository(
    cache: TrainingLogCache? = nil, _ transport: @escaping APIClient.Transport
  ) -> BackendStudentTrainingLogRepository {
    BackendStudentTrainingLogRepository(
      api: APIClient(transport: transport), session: AddedCacheSession(student: student),
      cache: cache ?? TrainingLogCache(directory: directory))
  }
}

@Test func addedLogsSurviveOfflineRestart() async throws {
  let fixture = AddedLogFixture(day: UUID(), exercise: UUID())
  defer { try? FileManager.default.removeItem(at: fixture.directory) }
  let online = try await fixture.repository(online: true).fetchAllLogs(
    studentID: fixture.student, in: fixture.range)
  try #require(online.isAuthoritative && online.added.map(\.id) == [fixture.setID])
  let reopened = try await fixture.repository(online: false).fetchAllLogs(
    studentID: fixture.student, in: fixture.range)
  #expect(reopened.added == online.added)
  #expect(!reopened.isAuthoritative)
}

@MainActor
@Test func addedCardContinuesAtNextIndexAfterOfflineRestart() async throws {
  let now = try Date("2026-10-14T12:00:00Z", strategy: .iso8601)
  let plan = StudentDemoSeed.makePlanView(today: now)
  let day = try #require(StudentPlanSequence(days: plan.days).cursorDay)
  let exercise = try #require(
    plan.days.flatMap(\.exercises).first { candidate in
      !day.exercises.contains { $0.exercise.id == candidate.exercise.id }
    }?.exercise)
  let fixture = AddedLogFixture(day: day.id, exercise: exercise.id)
  defer { try? FileManager.default.removeItem(at: fixture.directory) }
  let online = try await fixture.repository(online: true).fetchAllLogs(
    studentID: fixture.student, in: TodayWorkoutViewModel.planRange(for: plan, now: now))
  try #require(online.isAuthoritative && online.added.first?.id == fixture.setID)

  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(
      store: TestStudentPlanStore(seed: [fixture.student: plan])),
    logs: fixture.repository(online: false), now: { now })
  await model.load(dayID: day.id, studentID: fixture.student)
  let rows = try #require(model.currentDrafts)
  #expect(rows.first { $0.isStudentAdded }?.loggedSetID == fixture.setID)
  model.addStudentSet(exerciseID: exercise.id)
  let added = try #require(model.currentDrafts).filter {
    $0.isStudentAdded && $0.exerciseID == exercise.id
  }
  #expect(added.map(\.prescribed.setIndex) == [0, 1])
}

@Test func legacyPlannedFileSurvivesOfflineUpgrade() async throws {
  let fixture = AddedLogFixture(day: UUID(), exercise: UUID())
  defer { try? FileManager.default.removeItem(at: fixture.directory) }
  try FileManager.default.createDirectory(at: fixture.directory, withIntermediateDirectories: true)
  let setID = UUID()
  let json = """
    [{"id":"\(setID)","student_id":"\(fixture.student)","plan_exercise_id":"\(UUID())",
    "set_index":0,"logged_at":"2026-10-14T10:00:00Z","reps":5,"completed":true}]
    """
  let file = fixture.directory.appending(
    path: "student-\(fixture.student)-sets-1970-01-01-2027-01-16.json")
  try Data(json.utf8).write(to: file)
  let logs = try await fixture.repository(online: false).fetchAllLogs(
    studentID: fixture.student, in: fixture.range)
  #expect(logs.planned.map(\.id) == [setID])
  #expect(logs.added.isEmpty)
  #expect(!logs.isAuthoritative)
  #expect(try Data(contentsOf: file) == Data(json.utf8))
}

@Test(arguments: [false, true])
func deletedAddedLogStaysGoneAcrossRangesAndLateFetch(withVideo: Bool) async throws {
  let fixture = AddedLogFixture(day: UUID(), exercise: UUID())
  defer { try? FileManager.default.removeItem(at: fixture.directory) }
  let ranges = [
    fixture.range, Date(timeIntervalSince1970: 1_700_000_000)...fixture.range.upperBound,
  ]
  let keptID = UUID()
  let snapshot = fixture.response(also: keptID)
  let seed = fixture.repository { _ in snapshot }
  for range in ranges {
    let fetched = try await seed.fetchAllLogs(studentID: fixture.student, in: range)
    try #require(fetched.added.map(\.id) == [fixture.setID, keptID])
  }

  let (started, signal) = AsyncStream<Void>.makeStream()
  let (resume, release) = AsyncStream<Void>.makeStream()
  let shared = TrainingLogCache(directory: fixture.directory)
  let queue = fixture.repository(cache: shared) { request in
    #expect(request.httpMethod == "DELETE")
    return APIResponse(data: Data(), statusCode: 204)
  }
  let foreground = fixture.repository(cache: shared) { _ in
    signal.finish()
    for await _ in resume {}
    return snapshot
  }
  async let late = foreground.fetchAllLogs(studentID: fixture.student, in: fixture.range)
  for await _ in started {}
  do {
    defer { release.finish() }
    try await queue.deleteAddedSet(
      id: fixture.setID, studentID: fixture.student, videoID: withVideo ? UUID() : nil)
  }
  let result = try await late
  #expect(result.added.map(\.id) == [keptID])
  for range in ranges {
    let reopened = try await fixture.repository(online: false).fetchAllLogs(
      studentID: fixture.student, in: range)
    #expect(reopened.added.map(\.id) == [keptID])
  }
}

@Test func unwritableAddedFileKeepsRowsWithoutHoldingUpSync() async throws {
  let fixture = AddedLogFixture(day: UUID(), exercise: UUID())
  defer { try? FileManager.default.removeItem(at: fixture.directory) }
  // Only the added file is unwritable. The planned cache can still be used offline.
  let blocked = fixture.directory.appending(
    path: "student-\(fixture.student)-added-sets.json")
  try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
  let plannedID = UUID()
  let repository = fixture.repository { _ in fixture.response(plannedID: plannedID) }
  let result = try await repository.fetchAllLogs(studentID: fixture.student, in: fixture.range)
  #expect(result.planned.map(\.id) == [plannedID])
  #expect(result.added.map(\.id) == [fixture.setID])
  // The sync queue refuses to renumber sets from a snapshot that is not authoritative.
  #expect(result.isAuthoritative)
}

@Test func recordedAddedSetOverridesDiskWithoutHidingOtherSets() async throws {
  let fixture = AddedLogFixture(day: UUID(), exercise: UUID())
  defer { try? FileManager.default.removeItem(at: fixture.directory) }
  let keptID = UUID()
  let seed = fixture.repository { _ in fixture.response(also: keptID, numbered: true) }
  let snapshot = try await seed.fetchAllLogs(studentID: fixture.student, in: fixture.range)
  let original = try #require(snapshot.added.first)
  let cache = TrainingLogCache(directory: fixture.directory)
  let api = APIClient(transport: { request in
    guard request.httpMethod == "POST" else { throw URLError(.notConnectedToInternet) }
    let response = CreateSetLogResponseDTO(id: original.id, loggedAt: original.loggedAt)
    return APIResponse(data: try MeetPRCodec.encoder.encode(response), statusCode: 200)
  })
  let session = AddedCacheSession(student: fixture.student)
  let repository = BackendStudentTrainingLogRepository(api: api, session: session, cache: cache)
  let saved = try await repository.recordAddedSet(
    StudentAddedSetLog(
      id: original.id, studentID: fixture.student, planDayID: fixture.day,
      exerciseID: fixture.exercise, setIndex: 0, loggedAt: original.loggedAt,
      loggedDate: original.loggedDate, weightKg: 60, reps: 6, completed: true))
  let offline = try await fixture.repository(online: false).fetchAllLogs(
    studentID: fixture.student, in: fixture.range)
  #expect(saved.planSessionID == fixture.day)
  #expect(saved.planWeekNumber == 2 && saved.planDayNumber == 1)
  #expect(offline.added.filter { $0.id == original.id } == [saved])
  #expect(offline.added.contains { $0.id == keptID })
  #expect(!offline.isAuthoritative)

  let other = BackendStudentTrainingLogRepository(
    api: APIClient(transport: { _ in APIResponse(data: Data(), statusCode: 204) }),
    session: session, cache: cache)
  try await other.deleteAddedSet(id: saved.id, studentID: fixture.student)
  let afterDelete = try await repository.fetchAllLogs(studentID: fixture.student, in: fixture.range)
  #expect(afterDelete.added.map(\.id) == [keptID])
}

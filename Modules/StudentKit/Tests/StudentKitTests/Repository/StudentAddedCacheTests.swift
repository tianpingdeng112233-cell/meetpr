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
    session: AddedCacheSession(), cache: cache)
  let cached = try await repository.fetchAllLogs(studentID: studentID, in: range)
  #expect(!cached.isAuthoritative)
  #expect(!cached.isCompleteLedger)
}

private struct AddedCacheSession: SessionStateReader {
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

@Test func confirmedDeletionEvictsTheSetAcrossCachedDateRangesAndColdStart() async throws {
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

@Test func confirmedRemovalFromAPreviousAccountCannotConsumeAnOwnership404() async {
  let repository = BackendStudentTrainingLogRepository(
    api: APIClient(transport: { _ in
      Issue.record("The previous account's deletion used the current account's token")
      return APIResponse(data: Data(#"{"error":"SET_NOT_FOUND"}"#.utf8), statusCode: 404)
    }), session: AddedCacheSession(student: UUID()))
  await #expect(throws: SessionStateReaderError.self) {
    try await repository.deleteAddedSet(id: UUID(), studentID: UUID(), videoID: UUID())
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

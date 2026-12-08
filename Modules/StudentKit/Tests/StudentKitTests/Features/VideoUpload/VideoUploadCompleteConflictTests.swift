import CoreModels
import Foundation
import Networking
import RepositoryContracts
import Testing

@testable import StudentKit

@Test func uploadManagerReconcilesReadyComplete409AsUploaded() async throws {
  let harness = VideoUploadHarness()
  await harness.service.setCompleteError(VideoUploadCompleteConflict(status: .ready))

  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL,
    setLogID: UUID(),
    studentID: UUID()
  )
  _ = try await waitForStatus(harness.repository, id: record.id, oneOf: [.uploaded])

  #expect(await harness.service.abortCount == 0)
}

@Test(arguments: [VideoUploadRemoteStatus.aborted, .failed])
func uploadManagerRebuildsThreeTimesForTerminalComplete409(
  status: VideoUploadRemoteStatus
) async throws {
  let harness = VideoUploadHarness()
  await harness.service.setCompleteError(VideoUploadCompleteConflict(status: status))

  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL,
    setLogID: UUID(),
    studentID: UUID()
  )
  _ = try await waitForStatus(harness.repository, id: record.id, oneOf: [.failed])

  #expect(await harness.service.calls.filter { $0.hasPrefix("complete:") }.count == 4)
  #expect(await harness.service.abortCount == 4)
}

@Test(arguments: [VideoUploadRemoteStatus?.some(.completing), .none])
func uploadManagerRetriesTransientComplete409(
  status: VideoUploadRemoteStatus?
) async throws {
  let harness = VideoUploadHarness()
  await harness.service.setCompleteErrors([VideoUploadCompleteConflict(status: status)])

  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL,
    setLogID: UUID(),
    studentID: UUID()
  )
  _ = try await waitForStatus(harness.repository, id: record.id, oneOf: [.uploaded])

  #expect(await harness.service.calls.filter { $0.hasPrefix("complete:") }.count == 2)
  #expect(await harness.service.partAttempts.values.allSatisfy { $0 == 1 })
  #expect(await harness.service.abortCount == 0)
}

@Test func complete409PayloadDecodesBackendStatus() {
  let ready = APIError.httpStatus(
    409,
    Data(#"{"error":"UPLOAD_INVALID_STATE","status":"ready"}"#.utf8)
  )
  let completing = APIError.httpStatus(
    409,
    Data(#"{"error":"UPLOAD_INVALID_STATE","status":"completing"}"#.utf8)
  )
  let malformed = APIError.httpStatus(409, Data("not-json".utf8))

  #expect(VideoUploadCompleteConflict(apiError: ready).status == .ready)
  #expect(VideoUploadCompleteConflict(apiError: completing).status == .completing)
  #expect(VideoUploadCompleteConflict(apiError: malformed).status == nil)
}

@Test func suspendedVideoResumesWithItsUploadedPartsAfterLogin() async throws {
  let harness = VideoUploadHarness()
  let owner = UUID()
  await harness.manager.recoverInterruptedUploads(studentID: owner)
  await harness.service.setCompleteError(SessionStateReaderError.authenticationExpired)
  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: owner)
  try await waitUntil { await harness.service.calls.contains { $0.hasPrefix("complete:") } }
  let paused = try await waitForStatus(
    harness.repository, id: record.id, oneOf: [.pending, .failed])
  #expect(paused.awaitsStudentLogin)
  #expect(
    try JSONDecoder().decode(VideoAttachment.self, from: JSONEncoder().encode(paused)) == paused)
  #expect(paused.uploadRetryCount == 0)
  #expect(paused.firstUploadFailureAt == nil)
  #expect(paused.status == .pending)
  await harness.manager.recoverInterruptedUploads(studentID: UUID())
  await harness.service.setCompleteError(APIError.httpStatus(404, Data()))
  let session = UUID().uuidString
  await harness.manager.receiveBackgroundEvent(
    .sessionEventsFinished(identifier: session, completionToken: .init(sessionIdentifier: session)))
  #expect(await harness.service.calls.filter { $0.hasPrefix("complete:") }.count == 1)
  try #require(try await harness.repository.fetch(id: record.id) == paused)
  await harness.service.setCompleteError(nil)
  await harness.manager.recoverInterruptedUploads(studentID: record.studentID)
  _ = try await waitForStatus(harness.repository, id: record.id, oneOf: [.uploaded])
  #expect(await harness.service.partAttempts.values.allSatisfy { $0 == 1 })
}

/// Delegates to the in-memory store but refuses to persist the first pause marker.
private actor PauseSaveFailingRepository: VideoAttachmentRepository {
  let inner = InMemoryVideoAttachmentRepository()
  private var failedPause = false

  func save(_ attachment: VideoAttachment) async throws {
    if attachment.awaitsStudentLogin && !failedPause {
      failedPause = true
      throw CocoaError(.fileWriteOutOfSpace)
    }
    try await inner.save(attachment)
  }
  func persistUploadedPart(
    _ part: VideoUploadedPart, recordID: UUID, expectedUploadGeneration: Int
  ) async throws -> VideoAttachment? {
    try await inner.persistUploadedPart(
      part, recordID: recordID, expectedUploadGeneration: expectedUploadGeneration)
  }
  func fetch(id: UUID) async throws -> VideoAttachment? { try await inner.fetch(id: id) }
  func fetch(setLogID: UUID) async throws -> [VideoAttachment] {
    try await inner.fetch(setLogID: setLogID)
  }
  func fetchAll(studentID: UUID) async throws -> [VideoAttachment] {
    try await inner.fetchAll(studentID: studentID)
  }
  func delete(id: UUID) async throws { try await inner.delete(id: id) }
  func playbackURL(for attachment: VideoAttachment) async throws -> URL? { nil }
}

@Test func suspendedVideoStillResumesWhenThePauseMarkerFailsToSave() async throws {
  let service = MockVideoUploadService()
  let repository = PauseSaveFailingRepository()
  let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent("video-upload-tests-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  let sourceURL = directory.appending(path: "incoming.mov")
  try Data([0x01]).write(to: sourceURL)
  let manager = VideoUploadManager(
    service: service, exporter: MockVideoExporter(), repository: repository,
    configuration: VideoUploadHarness.testConfiguration(), filesDirectory: directory,
    retryScheduler: UploadRetryScheduler(backoffSeconds: [0, 0, 0, 0, 0], timeBoxSeconds: 1_800),
    failureNotifier: nil)
  let owner = UUID()
  await manager.recoverInterruptedUploads(studentID: owner)
  await service.setCompleteError(SessionStateReaderError.authenticationExpired)
  let record = try await manager.enqueue(sourceURL: sourceURL, setLogID: UUID(), studentID: owner)
  try await waitUntil { await service.calls.contains { $0.hasPrefix("complete:") } }
  // The pause marker was refused; give the failure path a moment to settle.
  try await waitUntil { try await repository.inner.fetch(id: record.id) != nil }
  await service.setCompleteError(nil)
  await manager.recoverInterruptedUploads(studentID: owner)
  _ = try await waitForStatus(repository, id: record.id, oneOf: [.uploaded])
}

@Test func invalidPartsRetriesOnlyCompleteAndNetworkErrorsDoNotSpendItsBudget() async throws {
  let harness = VideoUploadHarness()
  let mismatch = APIError.httpStatus(400, Data(#"{"error":"UPLOAD_INVALID_PARTS"}"#.utf8))
  await harness.service.setCompleteErrors([
    mismatch, APIError.httpStatus(503, Data()), mismatch, mismatch,
  ])
  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  _ = try await waitForStatus(harness.repository, id: record.id, oneOf: [.uploaded])
  #expect(await harness.service.calls.filter { $0.hasPrefix("complete:") }.count == 5)
  #expect(await harness.service.partAttempts.values.allSatisfy { $0 == 1 })
  #expect(await harness.service.abortCount == 0)
}

@Test func repeatedPartMismatchExhaustsThreeRebuiltSessions() async throws {
  let harness = VideoUploadHarness()
  await harness.service.setCompleteError(
    APIError.httpStatus(400, Data(#"{"error":"UPLOAD_INVALID_PARTS"}"#.utf8)))
  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  _ = try await waitForStatus(harness.repository, id: record.id, oneOf: [.failed])
  #expect(await harness.service.calls.filter { $0.hasPrefix("complete:") }.count == 16)
  #expect(await harness.service.calls.filter { $0.hasPrefix("initiate:") }.count == 4)
}

@Test func missingRemoteAfterPartProgressDoesNotExhaustRebuilds() async throws {
  let harness = VideoUploadHarness()
  await harness.service.setCompleteErrors(
    Array(repeating: APIError.httpStatus(404, Data()), count: 4))
  let video = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  let result = try await waitForStatus(
    harness.repository, id: video.id, oneOf: [.uploaded, .failed])
  #expect(result.status == .uploaded)
}

@Test(arguments: [1, 2])
func expiredSessionsCountOnlyConsecutiveRebuildsWithoutPartProgress(failingPart: Int) async throws {
  let harness = VideoUploadHarness()
  // Expire the original session first, then expire four rebuilt sessions after part 1.
  let failures = failingPart == 1 ? [1: 4] : [1: 1, 2: 4]
  await harness.service.setSignatureFailures(failures)
  let video = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  let result = try await waitForStatus(
    harness.repository, id: video.id, oneOf: [.uploaded, .failed])
  #expect(result.status == (failingPart == 1 ? .failed : .uploaded))
  #expect(await harness.service.partAttempts[1] == (failingPart == 1 ? 4 : 6))
}

@Test func foregroundLeavesLoginPausedVideoInItsQueue() async throws {
  let harness = VideoUploadHarness()
  let name = "paused.mp4"
  var paused = try makeRestoredRecord(id: UUID(), remoteID: UUID(), fileName: name)
  paused.status = .pending
  paused.awaitsStudentLogin = true
  try writeVideoFixture(fileName: name, harness: harness)
  try await harness.repository.save(paused)

  await harness.manager.resumeInForeground(studentID: paused.studentID)

  #expect(try await harness.repository.fetch(id: paused.id) == paused)
  #expect(await harness.service.cancelPartsCount == 0)
  #expect(await harness.service.partAttempts.isEmpty)
  #expect(FileManager.default.fileExists(atPath: harness.filesDirectory.appending(path: name).path))
}

@Test(arguments: [APIError.accountSuspended(rejectedToken: "expired"), .authInvalid])
func suspendedCompleteWaitsForOwnerLoginAndThenRetriesOnlyComplete(_ error: APIError) async throws {
  let harness = VideoUploadHarness()
  await harness.service.setCompleteErrors([error])
  let video = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  try await waitUntil {
    guard let record = try await harness.repository.fetch(id: video.id) else { return false }
    return record.awaitsStudentLogin || record.status == .uploaded || record.status == .failed
  }
  let paused = try #require(try await harness.repository.fetch(id: video.id))
  try #require(paused.awaitsStudentLogin && paused.status == .pending)
  let name = try #require(paused.localFileName)
  #expect(FileManager.default.fileExists(atPath: harness.filesDirectory.appending(path: name).path))
  #expect(!paused.transfer.hadNetworkFailure)
  #expect(paused.uploadRetryCount == 0)
  let attempts = await harness.service.partAttempts
  #expect(!attempts.isEmpty)
  await harness.manager.networkAvailabilityChanged(true)
  #expect(await harness.service.calls.filter { $0.hasPrefix("complete:") }.count == 1)

  await harness.manager.recoverInterruptedUploads(studentID: video.studentID)
  _ = try await waitForStatus(harness.repository, id: video.id, oneOf: [.uploaded])
  #expect(await harness.service.calls.filter { $0.hasPrefix("complete:") }.count == 2)
  #expect(await harness.service.partAttempts == attempts)
  #expect(await harness.service.abortCount == 0)
}

@Test func offlineCompleteWaitsForNetworkAndResumesWithoutLogin() async throws {
  let harness = VideoUploadHarness()
  let manager = VideoUploadManager(
    service: harness.service, exporter: MockVideoExporter(), repository: harness.repository,
    configuration: VideoUploadHarness.testConfiguration(), filesDirectory: harness.filesDirectory,
    failureNotifier: nil)
  await harness.service.setCompleteErrors([URLError(.notConnectedToInternet)])
  let video = try await manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  await manager.activeUploads[video.id]?.value
  let waiting = try #require(try await harness.repository.fetch(id: video.id))
  #expect(waiting.status == .pending)
  #expect(waiting.transfer.hadNetworkFailure && !waiting.awaitsStudentLogin)
  #expect(waiting.transfer.retryRequestAfter != nil)
  let name = try #require(waiting.localFileName)
  #expect(FileManager.default.fileExists(atPath: harness.filesDirectory.appending(path: name).path))
  #expect(await harness.service.calls.filter { $0.hasPrefix("complete:") }.count == 1)

  await manager.networkAvailabilityChanged(true)
  _ = try await waitForStatus(harness.repository, id: video.id, oneOf: [.uploaded])
  #expect(await harness.service.partAttempts.values.allSatisfy { $0 == 1 })
  #expect(await harness.service.calls.filter { $0.hasPrefix("complete:") }.count == 2)
}

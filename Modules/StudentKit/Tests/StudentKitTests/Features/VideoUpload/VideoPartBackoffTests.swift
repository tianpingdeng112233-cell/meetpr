import CoreModels
import Foundation
import Networking
import Testing

@testable import StudentKit

private final class PartAttemptClock: @unchecked Sendable {
  private let lock = NSLock()
  private var seconds = 0
  private var attempts: [Int] = []
  var date: Date { lock.withLock { Date(timeIntervalSince1970: Double(seconds)) } }
  var observed: [Int] { lock.withLock { attempts } }
  func advance(to time: Int) { lock.withLock { seconds = time } }
  func fail(_ error: any Error) throws {
    try lock.withLock {
      attempts.append(seconds)
      // Stop a broken hot loop while keeping its zero-time attempts visible.
      if attempts.count > 8 { throw VideoPartUploadFailure.httpStatus(422) }
      throw error
    }
  }
}

@Test(arguments: [
  503, 429, 408, URLError.timedOut.rawValue, URLError.notConnectedToInternet.rawValue,
])
func persistentPartErrorsRespectVideoBackoff(_ status: Int) async throws {
  let harness = VideoUploadHarness()
  let clock = PartAttemptClock()
  let error: any Error =
    status > 0
    ? VideoPartUploadFailure.httpStatus(status)
    : URLError(status == URLError.timedOut.rawValue ? .timedOut : .notConnectedToInternet)
  await harness.service.observeParts { _ in try clock.fail(error) }
  let manager = VideoUploadManager(
    service: harness.service, exporter: MockVideoExporter(), repository: harness.repository,
    configuration: VideoUploadHarness.testConfiguration(), filesDirectory: harness.filesDirectory,
    now: { clock.date })
  let record = try await manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  await manager.activeUploads[record.id]?.value
  for time in [1, 59, 60, 179, 180, 479, 480, 600, 1079, 1080, 1979, 1980, 2879, 2880] {
    clock.advance(to: time)
    if let generation = await manager.scheduledRetryGenerations[record.id] {
      await manager.retryTimerFired(recordID: record.id, generation: generation)
      await manager.activeUploads[record.id]?.value
    }
  }
  let attempts = clock.observed
  #expect(attempts.filter { $0 <= 600 }.count <= 5)
  #expect(try #require(attempts.dropFirst().first) - (attempts.first ?? 0) >= 60)
  #expect(attempts == [0, 60, 180, 480, 1080, 1980, 2880])
  let waiting = try #require(try await harness.repository.fetch(id: record.id))
  #expect(waiting.status == .pending)
  #expect(waiting.transfer.sessionRestarts == 0)
  #expect(waiting.transfer.invalidPartsRetries == 0)
  await manager.remove(attachmentID: record.id)
}

private enum BackoffInterruption: CaseIterable {
  case networkRestored, foreground, coldStart
}

@Test(arguments: BackoffInterruption.allCases)
private func partBackoffOnlyEndsEarlyOnDocumentedRecovery(_ event: BackoffInterruption) async throws
{
  let harness = VideoUploadHarness()
  let clock = PartAttemptClock()
  func makeManager() -> VideoUploadManager {
    VideoUploadManager(
      service: harness.service, exporter: MockVideoExporter(exportedBytes: 800),
      repository: harness.repository, configuration: VideoUploadHarness.testConfiguration(),
      filesDirectory: harness.filesDirectory, now: { clock.date })
  }
  let manager = makeManager()
  await harness.service.setPartFailures([1: 1])
  let record = try await manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  await manager.activeUploads[record.id]?.value
  clock.advance(to: 10)
  let waiting = try #require(try await harness.repository.fetch(id: record.id))
  let relaunched = makeManager()
  // A daemon wake in either process and a stale retry action cannot spend this window.
  await manager.continueDuringBackgroundWake(recordID: record.id)
  await relaunched.continueDuringBackgroundWake(recordID: record.id)
  await manager.retry(attachmentID: record.id)
  #expect(waiting.transfer.retryPartAfter == Date(timeIntervalSince1970: 60))
  #expect(await harness.service.partAttempts == [1: 1])
  #expect(await harness.service.scheduledPartIdentifiers.isEmpty)
  switch event {
  case .networkRestored:
    await manager.networkAvailabilityChanged(false)
    await manager.networkAvailabilityChanged(true)
  case .foreground: await manager.resumeInForeground(studentID: record.studentID)
  case .coldStart: await relaunched.recoverInterruptedUploads(studentID: record.studentID)
  }
  let delivered = try await waitForStatus(harness.repository, id: record.id, oneOf: [.uploaded])
  #expect(delivered.remoteAttachmentID == waiting.remoteAttachmentID)
  #expect(delivered.transfer.retryPartAfter == nil)
  #expect(await harness.service.partAttempts == [1: 2])
}

@Test func restoredPartFailuresShareTheVideoDeadline() async throws {
  let harness = VideoUploadHarness()
  let clock = PartAttemptClock()
  let manager = VideoUploadManager(
    service: harness.service, exporter: MockVideoExporter(), repository: harness.repository,
    configuration: VideoUploadHarness.testConfiguration(), filesDirectory: harness.filesDirectory,
    now: { clock.date })
  let record = try makeRestoredRecord(
    id: UUID(), remoteID: harness.service.remoteAttachmentID, fileName: "restored.mp4")
  try await harness.repository.save(record)
  try writeVideoFixture(fileName: "restored.mp4", harness: harness)
  await manager.activateBackgroundHandling()
  for (part, status) in [(2, 503), (3, 429)] {
    await harness.service.emitBackgroundEvent(
      BackgroundVideoPartEvent(
        identifier: VideoUploadPartIdentifier(recordID: record.id, partNumber: part, generation: 1),
        result: .failure(.httpStatus(status))))
    await harness.service.finishBackgroundEvents()
    try await waitUntil {
      try await harness.repository.fetch(id: record.id)?.transfer.reportedCodes.contains(
        "video.upload.part_http\(status)") == true
    }
    clock.advance(to: 30)
  }
  let waiting = try #require(try await harness.repository.fetch(id: record.id))
  #expect(waiting.uploadRetryCount == 1)
  #expect(waiting.transfer.retryPartAfter == Date(timeIntervalSince1970: 60))
  await manager.continueDuringBackgroundWake(recordID: record.id)
  #expect(await harness.service.scheduledPartIdentifiers.isEmpty)
  clock.advance(to: 60)
  await manager.continueDuringBackgroundWake(recordID: record.id)
  #expect(await harness.service.scheduledPartIdentifiers.map(\.partNumber) == [2])
  #expect(waiting.uploadedParts == record.uploadedParts)
  await manager.remove(attachmentID: record.id)
}

@Test(arguments: [true, false])
func healthWakesRespectAPIBackoff(failingInitiate: Bool) async throws {
  let harness = VideoUploadHarness()
  let clock = PartAttemptClock()
  if failingInitiate {
    await harness.service.setInitiateError(APIError.httpStatus(429, Data()))
  } else {
    await harness.service.setCompleteError(APIError.httpStatus(503, Data()))
  }
  let manager = VideoUploadManager(
    service: harness.service, exporter: MockVideoExporter(), repository: harness.repository,
    configuration: VideoUploadHarness.testConfiguration(), filesDirectory: harness.filesDirectory,
    now: { clock.date })
  let record = try await manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  await manager.activeUploads[record.id]?.value
  let prefix = failingInitiate ? "initiate:" : "complete:"
  var attempts = [0]
  for time in [5, 60, 65, 120, 180, 240, 300, 360, 420, 480, 540, 600] {
    clock.advance(to: time)
    let token = BackgroundUploadCompletionRegistry.shared.beginEvent(
      identifier: harness.service.backgroundSessionIdentifier)
    await manager.receiveBackgroundEvent(.recoveryWake(studentID: record.studentID, token: token))
    let count = await harness.service.calls.filter { $0.hasPrefix(prefix) }.count
    attempts.append(contentsOf: repeatElement(time, count: count - attempts.count))
  }
  #expect(attempts.count <= 5)
  #expect(attempts == [0, 60, 180, 480])
  await manager.remove(attachmentID: record.id)
}

@Test func restoredHealthWakeObservesNextNetworkRecovery() async throws {
  let harness = VideoUploadHarness()
  let clock = PartAttemptClock()
  func makeManager() -> VideoUploadManager {
    VideoUploadManager(
      service: harness.service, exporter: MockVideoExporter(), repository: harness.repository,
      filesDirectory: harness.filesDirectory, now: { clock.date })
  }
  let original = makeManager()
  await harness.service.setInitiateError(APIError.httpStatus(429, Data()))
  let video = try await original.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  await original.activeUploads[video.id]?.value
  let restored = makeManager()
  clock.advance(to: 5)
  let token = BackgroundUploadCompletionRegistry.shared.beginEvent(
    identifier: harness.service.backgroundSessionIdentifier)
  await restored.receiveBackgroundEvent(.recoveryWake(studentID: video.studentID, token: token))
  #expect(await harness.service.calls.count == 1)
  await restored.networkAvailabilityChanged(false)
  await restored.networkAvailabilityChanged(true)
  await restored.activeUploads[video.id]?.value
  #expect(await harness.service.calls.count == 2)
  await restored.remove(attachmentID: video.id)
}

@Test func dueBackgroundRetryRetainsAcknowledgementDuringWake() async throws {
  let harness = VideoUploadHarness()
  let name = "restored.mp4"
  var video = try makeRestoredRecord(id: UUID(), remoteID: UUID(), fileName: name)
  video.transfer.retryPartAfter = .distantPast
  video.transfer.sessionRestarts = 2
  try writeVideoFixture(fileName: name, harness: harness)
  try await harness.repository.save(video)
  await harness.service.suspendNextCancelLegacyParts()
  let recordID = video.id
  let wake = Task { await harness.manager.continueDuringBackgroundWake(recordID: recordID) }
  try await waitUntil { await harness.service.suspendedCancelLegacyPartsCount == 1 }
  let identifier = harness.service.backgroundSessionIdentifier
  let token = BackgroundUploadCompletionRegistry.shared.beginEvent(identifier: identifier)
  await harness.manager.receiveBackgroundEvent(
    .part(
      BackgroundVideoPartEvent(
        identifier: VideoUploadPartIdentifier(recordID: recordID, partNumber: 2, generation: 1),
        result: .success("etag-2"), completionToken: token)))
  await harness.service.releaseCancelLegacyParts()
  await wake.value
  let resumed = try #require(try await harness.repository.fetch(id: recordID))
  #expect(resumed.uploadedParts.map(\.partNumber) == [1, 2])
  #expect(resumed.transfer.sessionRestarts == 0)
  #expect(await harness.service.scheduledPartIdentifiers.map(\.partNumber) == [3])
}

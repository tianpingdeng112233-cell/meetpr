import Foundation
import Testing

@testable import Analytics
@testable import StudentKit

private let part400 = VideoPartUploadFailure.httpStatus(400)

@Test func part400RebuildsOnceAndDeliversWithoutNotifyingFailure() async throws {
  let harness = VideoUploadHarness()
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  let notifier = RecordingUploadFailureNotifier()
  let queue = EventQueueStore(directory: harness.filesDirectory.appending(path: "events"))
  let core = AnalyticsCore(queue: queue, installCrashCapture: { _, _ in nil })
  let analytics = Analytics(makeCore: { core })
  analytics.configure(
    baseURL: URL(fileURLWithPath: "/"), transport: { _, _ in throw CancellationError() },
    accessTokenProvider: { nil }, privacyNoticeConfirmed: true)
  let manager = VideoUploadManager(
    service: harness.service, exporter: MockVideoExporter(exportedBytes: 800),
    repository: harness.repository, configuration: VideoUploadHarness.testConfiguration(),
    filesDirectory: harness.filesDirectory, failureNotifier: notifier, analytics: analytics)
  await harness.service.setPartErrors([part400])

  let record = try await manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  let result = try await waitForStatus(
    harness.repository, id: record.id, oneOf: [.failed, .uploaded])

  let calls = await harness.service.calls.map { $0.hasPrefix("initiate:") ? "initiate" : $0 }
  #expect(calls == ["initiate", "part:1", "abort", "initiate", "part:1", "complete:1"])
  #expect(await notifier.notifiedCounts.isEmpty)
  try #require(result.status == .uploaded)
  try await waitUntil { await queue.events().filter { $0.name == .clientError }.count >= 2 }
  let codes = await queue.events().filter { $0.name == .clientError }.compactMap {
    $0.props["code"]
  }
  #expect(codes.count == 2)
  #expect(codes.contains(.enumCase("video.upload.part_http400")))
  #expect(codes.contains(.enumCase("video.upload.session_restart")))
}

@Test func part400ExhaustsThreeRebuildsAndDefersTheLastAbort() async throws {
  let notifier = RecordingUploadFailureNotifier()
  let harness = VideoUploadHarness(failureNotifier: notifier)
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  await harness.service.setPartErrors(Array(repeating: part400, count: 4))
  await harness.service.setAbortFailures(1, after: 3)

  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  let failed = try await waitForStatus(
    harness.repository, id: record.id, oneOf: [.failed, .uploaded])
  try await waitUntil { await harness.manager.activeUploads[record.id] == nil }

  #expect(failed.status == .failed)
  #expect(VideoDeliveryPresentation.hasFailure(failed))
  #expect(failed.remoteAttachmentID == nil)
  #expect(await harness.service.calls.filter { $0.hasPrefix("initiate:") }.count == 4)
  #expect(await harness.service.partAttempts == [1: 4])
  #expect(await harness.service.abortCount == 4)
  #expect(await notifier.notifiedCounts == [1])

  let cleanup = RemoteAttachmentCleanupStore(
    fileURL: harness.filesDirectory.appending(path: "pending-remote-cleanup.json"))
  #expect(try await cleanup.pendingAttachmentIDs() == [harness.service.remoteAttachmentID])
  let restarted = VideoUploadManager(
    service: harness.service, exporter: MockVideoExporter(), repository: harness.repository,
    configuration: VideoUploadHarness.testConfiguration(), filesDirectory: harness.filesDirectory,
    cleanupStore: cleanup)
  await restarted.recoverInterruptedUploads(studentID: record.studentID)
  #expect(await harness.service.abortCount == 5)
  #expect(try await cleanup.pendingAttachmentIDs().isEmpty)
  #expect(try await harness.repository.fetch(id: record.id)?.status == .failed)
}

@Test func part400ManualRetryStartsFreshFromCommittedExport() async throws {
  let exporter = RecoveringVideoExporter()
  await exporter.allowExports()
  let harness = VideoUploadHarness(exporter: exporter)
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  await harness.service.setPartErrors(Array(repeating: part400, count: 4))
  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  let failed = try await waitForStatus(
    harness.repository, id: record.id, oneOf: [.failed, .uploaded])
  try #require(failed.status == .failed)

  await harness.manager.retry(attachmentID: record.id)

  let result = try await waitForStatus(
    harness.repository, id: record.id, oneOf: [.failed, .uploaded])
  #expect(result.status == .uploaded)
  #expect(result.setLogID == record.setLogID)
  #expect(await harness.service.calls.filter { $0.hasPrefix("initiate:") }.count == 5)
  #expect(await exporter.exportAttempts == 1)
}

@Test(arguments: [true, false])
func part400InterruptedRebuildResumes(coldStart: Bool) async throws {
  let harness = VideoUploadHarness(exporter: MockVideoExporter(exportedBytes: 800))
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  // Interrupt the first PUT on the rebuilt session before any ETag is confirmed.
  await harness.service.setPartErrors([part400, CancellationError()])
  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  try await waitUntil { await harness.manager.activeUploads[record.id] == nil }
  let interrupted = try #require(try await harness.repository.fetch(id: record.id))
  #expect(interrupted.status != .failed)
  #expect(interrupted.transfer.sessionRestarts == 1)
  #expect(await harness.service.partAttempts == [1: 2])

  if coldStart {
    let restarted = VideoUploadManager(
      service: harness.service, exporter: MockVideoExporter(), repository: harness.repository,
      configuration: VideoUploadHarness.testConfiguration(), filesDirectory: harness.filesDirectory)
    await restarted.recoverInterruptedUploads(studentID: record.studentID)
  } else {
    await harness.manager.resumeInForeground(studentID: record.studentID)
  }

  let result = try await waitForStatus(
    harness.repository, id: record.id, oneOf: [.uploaded, .failed])
  #expect(result.status == .uploaded)
  #expect(await harness.service.partAttempts == [1: 3])
  #expect(await harness.service.calls.filter { $0.hasPrefix("initiate:") }.count == 2)
}

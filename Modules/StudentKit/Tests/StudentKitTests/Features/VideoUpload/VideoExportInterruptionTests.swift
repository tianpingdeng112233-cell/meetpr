import Foundation
import Testing

@testable import StudentKit

private actor InterruptedExporter: VideoExporting {
  private(set) var attempts = 0

  private var held = false
  private var continuation: CheckedContinuation<Void, Never>?

  func holdFirstAttempt() { held = true }

  func releaseFirstAttempt() {
    held = false
    continuation?.resume()
    continuation = nil
  }

  func durationSeconds(of sourceURL: URL) async throws -> Double { 30 }

  func export(from sourceURL: URL, to destinationURL: URL) async throws {
    attempts += 1
    if attempts == 1 {
      if held { await withCheckedContinuation { continuation = $0 } }
      try Data([0]).write(to: destinationURL)
      throw VideoExportFailure(
        step: .finishWriter, cause: NSError(domain: "AVFoundationErrorDomain", code: -11847))
    }
    try Data(contentsOf: sourceURL).write(to: destinationURL)
  }
}

@Test(arguments: [false, true])
func interruptedExportResumesFromOriginal(coldStart: Bool) async throws {
  let exporter = InterruptedExporter()
  let notifier = RecordingUploadFailureNotifier()
  let harness = VideoUploadHarness(exporter: exporter, failureNotifier: notifier)
  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  try await waitUntil { await exporter.attempts == 1 }
  try await waitUntil { await harness.manager.activeUploads[record.id] == nil }
  let waiting = try #require(try await harness.repository.fetch(id: record.id))
  #expect(waiting.status == .pending)
  #expect(waiting.uploadRetryCount == 0)
  #expect(await notifier.notifiedCounts.isEmpty)
  #expect(await harness.manager.retainedSourceURL(recordID: record.id) != nil)
  if coldStart {
    await harness.manager.recoverInterruptedUploads(studentID: record.studentID)
  } else {
    await harness.manager.resumeInForeground(studentID: record.studentID)
  }
  let delivered = try await waitForStatus(
    harness.repository, id: record.id, oneOf: [.uploaded, .failed])
  #expect(delivered.status == .uploaded)
  #expect(await exporter.attempts == 2)
}

@Test func foregroundDuringInterruptedExportUnwindStillRecovers() async throws {
  let exporter = InterruptedExporter()
  await exporter.holdFirstAttempt()
  let harness = VideoUploadHarness(exporter: exporter)
  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  try await waitUntil { await exporter.attempts == 1 }
  await harness.manager.resumeInForeground(studentID: record.studentID)
  await exporter.releaseFirstAttempt()
  let delivered = try await waitForStatus(harness.repository, id: record.id, oneOf: [.uploaded])
  #expect(delivered.setLogID == record.setLogID)
  #expect(await exporter.attempts == 2)
}

@Test(arguments: [-11818, -11819, -11839, -11840, -11847])
func nativeExportInterruptionsSkipTranscodeRetry(code: Int) async {
  let error = NSError(domain: "AVFoundationErrorDomain", code: code)
  let wrapper = NSError(domain: "reader", code: 1, userInfo: [NSUnderlyingErrorKey: error])
  var attempts: [VideoExportDecision] = []
  await #expect(throws: VideoExportInterruption.self) {
    try await VideoExportStrategy.run(initialDecision: .passthrough) { attempt in
      attempts.append(attempt)
      throw wrapper
    }
  }
  #expect(attempts == [.passthrough])
}

@Test func foregroundInterruptionRetriesWithoutAnotherActivation() async throws {
  let exporter = InterruptedExporter()
  let harness = VideoUploadHarness(exporter: exporter)
  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  let delivered = try await waitForStatus(harness.repository, id: record.id, oneOf: [.uploaded])
  #expect(delivered.setLogID == record.setLogID)
  #expect(await exporter.attempts == 2)
}

@Test func repeatedInterruptionsEventuallyRequireManualRetry() async throws {
  let exporter = RepeatedlyInterruptedExporter()
  let notifier = RecordingUploadFailureNotifier()
  let harness = VideoUploadHarness(exporter: exporter, failureNotifier: notifier)
  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  for attempt in 1...4 {
    try await waitUntil { await exporter.attempts == attempt }
    try await waitUntil { await harness.manager.activeUploads[record.id] == nil }
    if attempt < 4 {
      #expect(try await harness.repository.fetch(id: record.id)?.status == .pending)
      #expect(await notifier.notifiedCounts.isEmpty)
      await harness.manager.resumeInForeground(studentID: record.studentID)
    }
  }
  #expect(try await harness.repository.fetch(id: record.id)?.status == .failed)
  #expect(await notifier.notifiedCounts == [1])
  #expect(await harness.manager.retainedSourceURL(recordID: record.id) != nil)
}

private actor RepeatedlyInterruptedExporter: VideoExporting {
  private(set) var attempts = 0
  func durationSeconds(of sourceURL: URL) async throws -> Double { 30 }
  func export(from sourceURL: URL, to destinationURL: URL) async throws {
    attempts += 1
    throw VideoExportInterruption()
  }
}

private actor InterruptedDurationExporter: VideoExporting {
  let error: any Error
  var reads = 0

  init(error: any Error) { self.error = error }
  func durationSeconds(of sourceURL: URL) async throws -> Double {
    reads += 1
    if reads == 2 { throw error }
    return 30
  }

  func export(from sourceURL: URL, to destinationURL: URL) async throws {
    try Data(contentsOf: sourceURL).write(to: destinationURL)
  }
}

@Test func exportMetadataPreservesTypedUploadFailure() async throws {
  let harness = VideoUploadHarness(
    exporter: InterruptedDurationExporter(error: VideoUploadError.remoteTerminalState))
  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  let terminal = try await waitForStatus(
    harness.repository, id: record.id, oneOf: [.uploaded, .failed])
  #expect(terminal.status == .uploaded)
  #expect(terminal.transfer.reportedCodes.contains("video.upload.session_restart"))
}

@Test func metadataCancellationWhileTaskIsLiveRetriesExport() async throws {
  let harness = VideoUploadHarness(
    exporter: InterruptedDurationExporter(error: CancellationError()))
  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  let delivered = try await waitForStatus(harness.repository, id: record.id, oneOf: [.uploaded])
  #expect(delivered.uploadRetryCount == 0)
}

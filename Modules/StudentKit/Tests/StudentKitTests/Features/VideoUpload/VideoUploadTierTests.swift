import AVFoundation
import CoreModels
import Foundation
import Testing

@testable import StudentKit

@Test func slowTransferSelectsLowTierOnlyAfterARealSample() {
  #expect(VideoUploadTier.shouldSwitch(sent: 100, elapsed: 15, remaining: 1_000))
  #expect(!VideoUploadTier.shouldSwitch(sent: 0, elapsed: 15, remaining: 1_000))
  #expect(!VideoUploadTier.shouldSwitch(sent: 100, elapsed: 14, remaining: 1_000))
  #expect(!VideoUploadTier.shouldSwitch(sent: 100, elapsed: 15, remaining: 800))
}

@Test(arguments: [3610, 15, 25, 20])
func backgroundSpeedSampleExcludesPausedTime(elapsed: Int) async throws {
  let harness = VideoUploadHarness()
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  let now = Date(timeIntervalSince1970: Double(elapsed))
  let manager = VideoUploadManager(
    service: harness.service, exporter: MockVideoExporter(), repository: harness.repository,
    filesDirectory: harness.filesDirectory, now: { now })
  let name = "restored.mp4"
  var record = try makeRestoredRecord(
    id: UUID(), remoteID: harness.service.remoteAttachmentID, fileName: name)
  let partSize = 5 * 1_048_576
  record.sizeBytes = Int64(3 * partSize)
  record.transfer.sessionPartSize = partSize
  record.transfer.sampleStartedAt = Date(timeIntervalSince1970: 0)
  // One confirmed 5 MiB part. In the short windows only 16 KiB were new.
  record.transfer.sampleBytes = elapsed == 3610 ? 0 : Int64(partSize - 16_384)
  if elapsed == 25 { record.transfer.retryPartAfter = now }
  var root = URL(fileURLWithPath: #filePath)
  for _ in 0..<7 { root.deleteLastPathComponent() }
  let file = harness.filesDirectory.appending(path: name)
  try FileManager.default.copyItem(
    at: root.appending(path: "MeetPR/Resources/coach-demo-video.mp4"), to: file)
  let handle = try FileHandle(forWritingTo: file)
  try handle.truncate(atOffset: UInt64(record.sizeBytes))
  try handle.close()
  try await harness.repository.save(record)
  if elapsed == 20 {
    await manager.networkAvailabilityChanged(false)
    await manager.networkAvailabilityChanged(true)
  }
  await manager.continueDuringBackgroundWake(recordID: record.id)
  let resumed = try #require(try await harness.repository.fetch(id: record.id))
  #expect(resumed.transfer.usesLowRendition == (elapsed == 15))
  #expect((resumed.transfer.weakNetworkDetectedAt != nil) == (elapsed == 15))
}

@Test func newUploadsReuseRecentWeakNetworkForTenMinutes() {
  let date = Date()
  #expect(VideoUploadTier.startsLow(lastWeak: date, now: date.addingTimeInterval(599)))
  #expect(!VideoUploadTier.startsLow(lastWeak: date, now: date.addingTimeInterval(600)))
}

@Test func lowRenditionCapsVideoAudioAndCadence() {
  let low = LowVideoRendition()
  #expect(low.videoRate(source: 2_750_000) == 1_200_000)
  #expect(low.videoRate(source: 900_000) == 900_000)
  #expect(low.requiresFrameConversion(source: 60))
  #expect(!low.requiresFrameConversion(source: 30))
  #expect(!low.requiresFrameConversion(source: 24))
  #expect(low.frameRate == 30)
  #expect(low.audioChannels == 1)
  #expect(low.audioRate == 64_000)
}

#if os(macOS)
  private func mediaTool(_ name: String) -> URL? {
    ["/opt/homebrew/bin/", "/usr/local/bin/", "/usr/bin/"].map {
      URL(fileURLWithPath: $0 + name)
    }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
  }

  private func runMediaTool(_ name: String, arguments: [String]) throws -> String {
    let process = Process()
    process.executableURL = try #require(mediaTool(name))
    process.arguments = arguments
    let output = Pipe()
    process.standardOutput = output
    try process.run()
    let data = try output.fileHandleForReading.readToEnd() ?? Data()
    process.waitUntilExit()
    try #require(process.terminationStatus == 0)
    return try #require(String(data: data, encoding: .utf8))
  }

  @Test(.enabled(if: mediaTool("ffmpeg") != nil && mediaTool("ffprobe") != nil))
  func exportRealLowRendition() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let source = directory.appending(path: "source.mp4")
    let result = directory.appending(path: "low.mp4")
    _ = try runMediaTool(
      "ffmpeg",
      arguments: [
        "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=1280x720:rate=60",
        "-f", "lavfi", "-i", "anoisesrc=seed=122:sample_rate=48000", "-t", "5",
        "-c:v", "libx264", "-b:v", "2750k", "-c:a", "aac", "-b:a", "96k", "-ac", "2",
        source.path,
      ])
    try await AVFoundationVideoExporter(low: LowVideoRendition()).exportForUpload(
      from: source, to: result)
    let streams = try runMediaTool(
      "ffprobe",
      arguments: [
        "-v", "error", "-show_entries",
        "stream=codec_name,width,height,avg_frame_rate,bit_rate,channels",
        "-of", "compact", result.path,
      ])
    print("[122] ffprobe", streams)
    #expect(streams.contains("codec_name=h264|width=1280|height=720"))
    #expect(streams.contains("avg_frame_rate=30/1"))
    #expect(streams.contains("codec_name=aac|channels=1"))
    let asset = AVURLAsset(url: result)
    let video = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let audio = try #require(try await asset.loadTracks(withMediaType: .audio).first)
    #expect((900_000...1_500_000).contains(try await video.load(.estimatedDataRate)))
    #expect((48_000...80_000).contains(try await audio.load(.estimatedDataRate)))
  }
  @Test(.enabled(if: mediaTool("ffprobe") != nil))
  func exportBundledTrainingMovieAtLowTier() async throws {
    var root = URL(fileURLWithPath: #filePath)
    for _ in 0..<7 { root.deleteLastPathComponent() }
    let source = root.appending(path: "MeetPR/Resources/coach-demo-video.mp4")
    let result = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mp4")
    defer { try? FileManager.default.removeItem(at: result) }
    try await AVFoundationVideoExporter(low: LowVideoRendition()).exportForUpload(
      from: source, to: result)
    let streams = try runMediaTool(
      "ffprobe",
      arguments: [
        "-v", "error", "-show_entries",
        "stream=codec_name,width,height,avg_frame_rate,bit_rate,channels",
        "-of", "compact", result.path,
      ])
    print("[122] training movie", streams)
    #expect(streams.contains("codec_name=h264|width=720|height=1280"))
    #expect(streams.contains("avg_frame_rate=30/1"))
    #expect(streams.contains("codec_name=aac|channels=1"))
  }
#endif

@Test func failedPartLeavesSiblingsAndSessionIntact() async throws {
  let harness = VideoUploadHarness(
    configuration: VideoUploadHarness.testConfiguration(maxConcurrentParts: 3))
  await harness.service.setPartFailures([2: 2])
  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  let uploaded = try await waitForStatus(harness.repository, id: record.id, oneOf: [.uploaded])
  #expect(uploaded.transfer.hadNetworkFailure)
  #expect(await harness.service.partAttempts == [1: 1, 2: 3, 3: 1])
  #expect(await harness.service.cancelPartsCount == 0)
  #expect(uploaded.transfer.reportedCodes == ["video.upload.part_unknown"])
}

@Test func newWeakSessionsUseSmallerSerialPartsAndExistingGeometrySurvivesFailure() async throws {
  let harness = VideoUploadHarness(configuration: VideoUploadConfiguration())
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  var record = VideoAttachment(
    id: UUID(), setLogID: UUID(), studentID: UUID(), status: .pending,
    contentType: "video/mp4", durationSeconds: 30, sizeBytes: 7 * 1_048_576,
    localFileName: "clip.mp4",
    recordedAt: Date())
  let normal = try await harness.manager.initiate(record, partCount: 2)
  #expect(normal.transfer.sessionPartSize == 5 * 1_048_576)
  #expect(normal.transfer.sessionUsesWeakNetwork == false)
  #expect(await harness.manager.concurrency(for: normal) == 3)
  var interrupted = normal
  interrupted.transfer.hadNetworkFailure = true
  #expect(await harness.manager.partSize(for: interrupted) == 5 * 1_048_576)
  #expect(await harness.manager.concurrency(for: interrupted) == 3)
  #expect(await harness.manager.abandonRemoteSession(record: &interrupted))
  #expect(interrupted.transfer.sessionPartSize == nil)
  #expect(interrupted.transfer.sessionUsesWeakNetwork == nil)
  #expect(await harness.manager.concurrency(for: interrupted) == 1)
  #expect(await harness.manager.partSize(for: interrupted) == 1_048_576)
  for low in [false, true] {
    record.transfer.hadNetworkFailure = !low
    record.transfer.usesLowRendition = low
    let weak = try await harness.manager.initiate(record, partCount: 7)
    #expect(weak.transfer.sessionPartSize == 1_048_576)
    #expect(weak.transfer.sessionUsesWeakNetwork == true)
    #expect(await harness.manager.concurrency(for: weak) == 1)
  }
}

@Test func selectedLowFileSurvivesRestartAndFastNetwork() async throws {
  let harness = VideoUploadHarness()
  var record = VideoAttachment(
    id: UUID(), setLogID: UUID(), studentID: UUID(), status: .pending,
    contentType: "video/mp4", durationSeconds: 30, sizeBytes: 3, recordedAt: Date(),
    uploadGeneration: 8)
  record.transfer.usesLowRendition = true
  record.transfer.weakNetworkDetectedAt = Date().addingTimeInterval(-3_600)
  let low = await harness.manager.lowURL(for: record)
  try Data([1, 2, 3]).write(to: low)
  try await harness.repository.save(record)
  await harness.manager.recoverInterruptedUploads(studentID: record.studentID)
  let delivered = try await waitForStatus(harness.repository, id: record.id, oneOf: [.uploaded])
  #expect(delivered.transfer.usesLowRendition)
  #expect(await harness.service.partAttempts == [1: 1])
}

@Test func restoredBatchKeepsSessionInvalidationWhenAnotherPartTimesOut() {
  var restored = RestoredBackgroundRecord()
  restored.add(.httpStatus(403))
  restored.add(.network(.timedOut))
  restored.add(.cancelled)
  restored.add(.network(.timedOut))
  #expect(restored.failure == .httpStatus(403))
  #expect(restored.failures.count == 3)
}

@Test(arguments: [false, true])
func failedLowExportSchedulesNormalPartsInSameWake(interrupted: Bool) async throws {
  let harness = VideoUploadHarness()
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  let now = Date()
  let manager = VideoUploadManager(
    service: harness.service, exporter: MockVideoExporter(),
    lowExporter: FailedLowExporter(interrupted: interrupted), repository: harness.repository,
    configuration: VideoUploadHarness.testConfiguration(), filesDirectory: harness.filesDirectory,
    now: { now })
  var record = try makeRestoredRecord(
    id: UUID(), remoteID: harness.service.remoteAttachmentID, fileName: "normal.mp4")
  record.transfer.sessionPartSize = 1024
  record.transfer.sampleStartedAt = now.addingTimeInterval(-15)
  record.transfer.sampleBytes = 1023
  try writeVideoFixture(fileName: "normal.mp4", harness: harness)
  try await harness.repository.save(record)

  await manager.continueDuringBackgroundWake(recordID: record.id)

  let resumed = try #require(try await harness.repository.fetch(id: record.id))
  #expect(await harness.service.cancelPartsCount == 1)
  #expect(await harness.service.scheduledPartIdentifiers.map(\.partNumber) == [2])
  #expect(resumed.remoteAttachmentID == record.remoteAttachmentID)
  #expect(resumed.uploadedParts == record.uploadedParts)
  #expect(!resumed.transfer.usesLowRendition)
  #expect(resumed.transfer.lowUnavailable == !interrupted)
}

private struct FailedLowExporter: VideoExporting {
  let interrupted: Bool
  func durationSeconds(of sourceURL: URL) async throws -> Double { 30 }
  func export(from sourceURL: URL, to destinationURL: URL) async throws {
    if interrupted { throw VideoExportInterruption() }
    throw LowVideoExportError.frameRateUnavailable
  }
}

@Test(arguments: [false, true])
func weakUploadsRespectPartLimitAndRemainSerial(low: Bool) async throws {
  let harness = VideoUploadHarness(configuration: .default)
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  let unit = 1_048_576
  var record = VideoAttachment(
    id: UUID(), setLogID: UUID(), studentID: UUID(), status: .pending,
    contentType: "video/mp4", durationSeconds: 1_800, sizeBytes: 0, recordedAt: Date())
  record.transfer.usesLowRendition = low
  record.transfer.hadNetworkFailure = !low
  for (bytes, expected) in [
    (1, 1), (200 * unit, 1), (200 * unit + 1, 2), (400 * unit, 2),
    (400 * unit + 1, 3), (800 * unit, 4), (820 * unit, 5), (1_000 * unit, 5),
  ] {
    record.sizeBytes = Int64(bytes)
    let size = await harness.manager.partSize(for: record)
    #expect(size == expected * unit)
    let count = try VideoFileChunker(partSizeBytes: size).partCount(totalBytes: record.sizeBytes)
    #expect(count <= 200)
    let initiated = try await harness.manager.initiate(record, partCount: count)
    #expect(initiated.transfer.sessionPartSize == size)
    #expect(await harness.manager.concurrency(for: initiated) == 1)
  }
}

@Test func legacySessionsInferConcurrencyFromStoredPartSize() async throws {
  let harness = VideoUploadHarness(configuration: .default)
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  var record = try makeRestoredRecord(
    id: UUID(), remoteID: harness.service.remoteAttachmentID, fileName: "legacy.mp4")
  record.transfer.hadNetworkFailure = true
  #expect(await harness.manager.concurrency(for: record) == 3)
  record.transfer.hadNetworkFailure = false
  record.transfer.sessionPartSize = 2 * 1_048_576
  #expect(await harness.manager.concurrency(for: record) == 1)
  record.transfer.sessionPartSize = 5 * 1_048_576
  record.transfer.usesLowRendition = true
  #expect(await harness.manager.concurrency(for: record) == 1)
}

@Test func weakFiveMiBSessionStaysSerialAfterRelaunch() async throws {
  let harness = VideoUploadHarness(configuration: .default)
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  var record = VideoAttachment(
    id: UUID(), setLogID: UUID(), studentID: UUID(), status: .pending,
    contentType: "video/mp4", durationSeconds: 1_800, sizeBytes: 820 * 1_048_576, recordedAt: Date()
  )
  record.transfer.hadNetworkFailure = true
  #expect(await harness.manager.concurrency(for: record) == 1)
  let initiated = try await harness.manager.initiate(record, partCount: 164)
  let data = try JSONEncoder().encode(initiated)
  var restored = try JSONDecoder().decode(VideoAttachment.self, from: data)
  #expect(restored.transfer.sessionPartSize == 5 * 1_048_576)
  #expect(restored.transfer.sessionUsesWeakNetwork == true)
  restored.transfer.hadNetworkFailure = false
  #expect(await harness.manager.concurrency(for: restored) == 1)
}

@Test func backgroundRetryKeepsStoredPartsAndResumesNormalConcurrency() async throws {
  let harness = VideoUploadHarness(configuration: .default)
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  var record = try makeRestoredRecord(
    id: UUID(), remoteID: harness.service.remoteAttachmentID, fileName: "interrupted.mp4")
  record.transfer.hadNetworkFailure = true
  record.transfer.sessionPartSize = 5 * 1_048_576
  record.sizeBytes = 13 * 1_048_576
  let data = try JSONEncoder().encode(record)
  record = try JSONDecoder().decode(VideoAttachment.self, from: data)
  #expect(record.transfer.sessionUsesWeakNetwork == nil)
  let file = await harness.manager.fileURL(for: record)
  try Data().write(to: file)
  let handle = try FileHandle(forWritingTo: file)
  try handle.truncate(atOffset: UInt64(record.sizeBytes))
  try handle.close()
  try await harness.repository.save(record)

  await harness.manager.continueDuringBackgroundWake(recordID: record.id)

  let restored = try #require(try await harness.repository.fetch(id: record.id))
  #expect(restored.uploadedParts == record.uploadedParts)
  #expect(restored.remoteAttachmentID == record.remoteAttachmentID)
  #expect(restored.transfer.sessionPartSize == 5 * 1_048_576)
  #expect(await harness.service.scheduledPartIdentifiers.map(\.partNumber) == [2, 3])
}

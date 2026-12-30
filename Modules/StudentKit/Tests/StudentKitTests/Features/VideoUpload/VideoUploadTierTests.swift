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

  private func makeFrameRateClip(_ url: URL, fps: Int, bitrate: String) throws {
    _ = try runMediaTool(
      "ffmpeg",
      arguments: [
        "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=720x1280:rate=\(fps)",
        "-t", "3", "-c:v", "libx264", "-threads", "1", "-preset", "ultrafast",
        "-bf", "0", "-g", "\(fps)", "-b:v", bitrate, url.path,
      ])
  }

  @Test(.enabled(if: mediaTool("ffmpeg") != nil))
  @MainActor func deliveryConfirmUsesOnlySourceMetadataReadyAtTap() async throws {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let camera = directory.appending(path: "camera.mp4")
    let album = directory.appending(path: "album.mp4")
    try makeFrameRateClip(camera, fps: 60, bitrate: "2300k")
    try makeFrameRateClip(album, fps: 30, bitrate: "2300k")

    let events = EventSample()
    let submission = VideoSubmission(
      studentID: UUID(), target: nil, observer: { _ in (UUID(), events.recorder) })
    await submission.preloadFrameRate(from: camera)
    submission.confirm(sourceURL: camera)
    let first = try #require(events.props("delivery").first)
    #expect(first["source"] == .enumCase("camera"))
    #expect(first["fps"] == .enumCase("60"))
    _ = submission.consume()

    let trim = VideoTrimSession(
      sourceURL: album, maxDurationSeconds: 120, source: .album, recorder: nil,
      submission: submission, onSave: { _ in }, onCancel: {}, onFailure: {})
    trim.confirmUpload()
    let early = try #require(events.props("delivery").last)
    #expect(early["source"] == .enumCase("album"))
    #expect(early["fps"] == .enumCase("unknown"))
    await trim.preloadFrameRate()
    trim.confirmUpload()
    #expect(events.props("delivery") == [first, early])
    _ = submission.consume()

    trim.confirmUpload()
    let ready = try #require(events.props("delivery").last)
    #expect(ready["source"] == .enumCase("album"))
    #expect(ready["fps"] == .enumCase("30"))
    #expect(ready["send_id"] != early["send_id"])
    #expect(trim.saved(editedVideoPath: camera.path))
    #expect(events.props("delivery") == [first, early, ready])
  }

  @Test(.enabled(if: mediaTool("ffmpeg") != nil && mediaTool("ffprobe") != nil))
  func normalUploadPreservesTrimmedFrameRate() async throws {
    try await checkNormalUpload(fps: 60, bitrate: "2300k", decision: .passthrough)
    try await checkNormalUpload(fps: 60, bitrate: "8000k", decision: .transcode)
    try await checkNormalUpload(fps: 30, bitrate: "2300k", decision: .passthrough)
  }

  private func checkNormalUpload(
    fps: Int, bitrate: String, decision: VideoExportDecision
  ) async throws {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let source = directory.appending(path: "source.mp4")
    let result = directory.appending(path: "normal.mp4")
    try makeFrameRateClip(source, fps: fps, bitrate: bitrate)
    var range = VideoTrimSelection(sourceDurationSeconds: 3, maxDurationSeconds: 120)
    range.moveStart(to: 1)
    range.moveEnd(to: 2)
    let clip = try await PassthroughVideoTrimExporter().export(sourceURL: source, selection: range)
    defer { try? FileManager.default.removeItem(at: clip) }
    let asset = AVURLAsset(url: clip)
    let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let exporter = AVFoundationVideoExporter()
    #expect(try await exporter.exportDecision(videoTrack: track, audioTrack: nil) == decision)
    try await exporter.exportForUpload(from: clip, to: result)
    for file in [clip, result] {
      let stream = try runMediaTool(
        "ffprobe",
        arguments: [
          "-v", "error", "-select_streams", "v:0", "-show_entries",
          "stream=codec_name,width,height,avg_frame_rate,bit_rate", "-of", "compact", file.path,
        ])
      print("[148]", decision, file == clip ? "trim" : "normal", stream)
      #expect(stream.contains("avg_frame_rate=\(fps)/1"))
    }
    let before = try await compressedSampleFingerprints(at: clip, mediaType: .video)
    let after = try await compressedSampleFingerprints(at: result, mediaType: .video)
    #expect((before == after) == (decision == .passthrough))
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
  var record = VideoAttachment(
    id: UUID(), setLogID: UUID(), studentID: UUID(), status: .pending,
    contentType: "video/mp4", durationSeconds: 30, sizeBytes: 7 * 1_048_576,
    localFileName: "clip.mp4",
    recordedAt: Date())
  let normal = try await harness.manager.initiate(record, partCount: 2)
  #expect(normal.transfer.sessionPartSize == 5 * 1_048_576)
  #expect(await harness.manager.concurrency(for: normal) == 3)
  var interrupted = normal
  interrupted.transfer.hadNetworkFailure = true
  #expect(await harness.manager.partSize(for: interrupted) == 5 * 1_048_576)
  #expect(await harness.manager.concurrency(for: interrupted) == 3)
  for low in [false, true] {
    record.transfer.hadNetworkFailure = !low
    record.transfer.usesLowRendition = low
    let weak = try await harness.manager.initiate(record, partCount: 7)
    #expect(weak.transfer.sessionPartSize == 1_048_576)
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

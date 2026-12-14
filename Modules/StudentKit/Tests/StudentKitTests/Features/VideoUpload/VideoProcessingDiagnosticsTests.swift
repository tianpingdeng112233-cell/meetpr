import AVFoundation
import Foundation
import Testing

@testable import Analytics
@testable import StudentKit

@Test("Video failures enqueue only bounded symbolic diagnostics for every stage")
func videoProcessingDiagnosticsPayloads() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let queue = EventQueueStore(directory: directory)
  let core = AnalyticsCore(queue: queue, installCrashCapture: { _, _ in nil })
  let analytics = Analytics(makeCore: { core })
  analytics.configure(
    baseURL: URL(fileURLWithPath: "/"), transport: { _, _ in throw CancellationError() },
    accessTokenProvider: { nil }, privacyNoticeConfirmed: true)
  let diagnostics = VideoProcessingDiagnostics(analytics: analytics)
  let privateError = NSError(
    domain: NSCocoaErrorDomain, code: 260,
    userInfo: [NSLocalizedDescriptionKey: "/private/student/movie.mov cannot be read"])
  for stage in VideoProcessingStage.allCases {
    diagnostics.report(stage, error: privateError)
  }
  diagnostics.report(.picker, code: .noTransferable)
  diagnostics.report(.trimInfo, code: .invalidSource)
  diagnostics.report(.duration, code: .tooLong)
  diagnostics.report(.export, error: NSError(domain: "/private/movie.mov", code: -9))
  diagnostics.report(.export, error: VideoUploadError.exportFailed("/private/movie.mov secret"))
  for _ in 0..<100 where await queue.count() < 10 {
    try await Task.sleep(for: .milliseconds(10))
  }
  let events = await queue.events()
  #expect(events.count == 10)
  try expectPrivateVideoPayloads(events)
  let codes = Set(
    events.compactMap { event -> String? in
      guard case .enumCase(let code) = event.props["code"] else { return nil }
      return code
    })
  for stage in ["picker", "trim_info", "trim_export", "duration", "export"] {
    #expect(codes.contains("video.\(stage).COCOA_260"))
  }
  #expect(codes.contains("video.picker.NO_TRANSFERABLE"))
  #expect(codes.contains("video.trim_info.INVALID_SOURCE"))
  #expect(codes.contains("video.duration.TOO_LONG"))
  #expect(codes.contains("video.export.UNKNOWN_-9"))
  #expect(codes.contains("video.export.EXPORT_FAILED"))
}

@Test("Two short Photos reads report a fixed picker code")
func incompleteAlbumVideoDiagnostic() async throws {
  let event = try await recordedVideoDiagnostic(AlbumVideoImportError.incomplete)
  #expect(event.props["code"] == .enumCase("video.picker.ERR_INCOMPLETE_VIDEO"))
}

@Test("Cancellation and failures after dismissal do not enqueue video diagnostics")
func videoProcessingDiagnosticsIgnoreCancellation() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let queue = EventQueueStore(directory: directory)
  let core = AnalyticsCore(queue: queue, installCrashCapture: { _, _ in nil })
  let analytics = Analytics(makeCore: { core })
  analytics.configure(
    baseURL: URL(fileURLWithPath: "/"), transport: { _, _ in throw CancellationError() },
    accessTokenProvider: { nil }, privacyNoticeConfirmed: true)
  let diagnostics = VideoProcessingDiagnostics(analytics: analytics)
  diagnostics.report(.picker, error: CancellationError())
  diagnostics.report(
    .trimExport, error: NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled))
  diagnostics.report(.picker, code: .noTransferable, isActive: false)
  let cancelled = NSError(
    domain: AVFoundationErrorDomain, code: AVError.operationCancelled.rawValue)
  diagnostics.report(.export, error: VideoExportFailure(step: .startReader, cause: cancelled))
  diagnostics.report(
    .export,
    error: VideoExportFailure(
      step: .finishWriter,
      cause:
        NSError(
          domain: AVFoundationErrorDomain, code: -11800, userInfo: [NSUnderlyingErrorKey: cancelled]
        )))
  let task = Task {
    withUnsafeCurrentTask { $0?.cancel() }
    diagnostics.report(.export, error: VideoUploadError.exportFailed("late"))
  }
  await task.value
  // A following event is the queue barrier; cancelled calls must add nothing.
  diagnostics.report(.picker, code: .noTransferable)
  for _ in 0..<100 where await queue.count() < 1 {
    try await Task.sleep(for: .milliseconds(10))
  }
  #expect(await queue.count() == 1)
}

@Test(
  "Picker error domains use fixed symbols without exposing private details",
  arguments: [
    ("CoreTransferable.TransferableSupportError", "TRANSFER"),
    ("PHPhotosErrorDomain", "PHOTOS"),
    ("NSItemProviderErrorDomain", "ITEMPROVIDER"),
    ("CloudPhotoLibraryErrorDomain", "CLOUDPHOTO"),
    ("/private/movie.mov secret", "UNKNOWN"),
  ])
func videoProcessingDiagnosticsPickerDomains(domain: String, symbol: String) async throws {
  let error = NSError(
    domain: domain, code: -9,
    userInfo: [NSLocalizedDescriptionKey: "/private/movie.mov secret"])
  let event = try await recordedVideoDiagnostic(error)
  #expect(event.props["code"] == .enumCase("video.picker.\(symbol)_-9"))
}

@Test(
  "Picker diagnostics include only one sanitized underlying error",
  arguments: [("PHPhotosErrorDomain", "PHOTOS"), ("/private/movie.mov secret", "UNKNOWN")])
func videoProcessingDiagnosticsUnderlyingError(domain: String, symbol: String) async throws {
  let underlying = NSError(
    domain: domain, code: -1,
    userInfo: [
      NSLocalizedDescriptionKey: "/private/movie.mov secret",
      NSUnderlyingErrorKey: NSError(domain: NSURLErrorDomain, code: -1009),
    ])
  let error = NSError(
    domain: "CoreTransferable.TransferableSupportError", code: 0,
    userInfo: [NSUnderlyingErrorKey: underlying])
  let event = try await recordedVideoDiagnostic(error)
  #expect(event.props["code"] == .enumCase("video.picker.TRANSFER_0.\(symbol)_-1"))
}

@Test(
  "Diagnostics retain the top-level error when its underlying segment exceeds 64 characters",
  arguments: [
    (
      VideoProcessingStage.picker, 12_345_678_901,
      "video.picker.ITEMPROVIDER_9223372036854775807.PHOTOS_12345678901"
    ),
    (.picker, 123_456_789_012, "video.picker.ITEMPROVIDER_9223372036854775807"),
    (.trimExport, 12_345_678_901, "video.trim_export.ITEMPROVIDER_9223372036854775807"),
    (.picker, Int.min, "video.picker.ITEMPROVIDER_9223372036854775807"),
  ])
func videoProcessingDiagnosticsCodeLength(
  stage: VideoProcessingStage, underlyingCode: Int, expectedCode: String
) async throws {
  let error = NSError(
    domain: "NSItemProviderErrorDomain", code: Int.max,
    userInfo: [
      NSUnderlyingErrorKey: NSError(domain: "PHPhotosErrorDomain", code: underlyingCode)
    ])
  let event = try await recordedVideoDiagnostic(error, stage: stage)
  #expect(event.props["code"] == .enumCase(expectedCode))
}

@Test("An unreadable movie records the failed track operation and AVFoundation code")
func exportTrackFailureDiagnostic() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let source = directory.appending(path: "private-secret.mov")
  try Data("invalid movie".utf8).write(to: source)
  let asset = AVURLAsset(url: source)
  let expected: NSError
  do {
    _ = try await asset.loadTracks(withMediaType: .video)
    Issue.record("Corrupt movie unexpectedly loaded")
    return
  } catch { expected = error as NSError }
  #expect(expected.domain == AVFoundationErrorDomain)

  let exporter: any VideoExporting = AVFoundationVideoExporter()
  let output = directory.appending(path: "output.mp4")
  do {
    try await exporter.exportForUpload(from: source, to: output)
    Issue.record("Corrupt movie unexpectedly exported")
  } catch {
    let event = try await recordedVideoDiagnostic(error, stage: .export)
    guard case .enumCase(let code) = event.props["code"] else {
      Issue.record("Missing export diagnostic")
      return
    }
    #expect(
      code.split(separator: ".").prefix(4).joined(separator: ".")
        == "video.export.video_tracks.AV_\(expected.code)")
    print("Corrupt movie diagnostic: \(code)")
  }
  #expect(!FileManager.default.fileExists(atPath: output.path))
}

@Test("Writer diagnostics keep the step and the signed native cause within the server limit")
func exportWriterFailureDiagnostics() async throws {
  let native = NSError(
    domain: AVFoundationErrorDomain, code: -11800,
    userInfo: [
      NSLocalizedDescriptionKey: "private-secret.mov",
      NSUnderlyingErrorKey: NSError(domain: "CoreMediaErrorDomain", code: -12909),
    ])
  let failure = VideoExportFailure(step: .appendVideo, cause: native)
  let event = try await recordedVideoDiagnostic(failure, stage: .export)
  #expect(event.props["code"] == .enumCase("video.export.append_video.AV_-11800.COREMEDIA_-12909"))

  let long = VideoExportFailure(
    step: .finishWriter,
    cause: NSError(
      domain: "NSItemProviderErrorDomain", code: Int.min,
      userInfo: [NSUnderlyingErrorKey: native]))
  let bounded = try await recordedVideoDiagnostic(long, stage: .export)
  #expect(bounded.props["code"] == .enumCase("video.export.finish_writer.ITEMPROVIDER_\(Int.min)"))

  let guardFailure = VideoExportFailure(
    step: .selectTrack, cause: VideoUploadError.exportFailed("secret"))
  let stepOnly = try await recordedVideoDiagnostic(guardFailure, stage: .export)
  #expect(stepOnly.props["code"] == .enumCase("video.export.select_track"))
}

@Test("An AAC append failure records the input rate, AAC output settings and both native codes")
func audioEncodeFailureDiagnostic() async throws {
  let native = NSError(
    domain: AVFoundationErrorDomain, code: -11861,
    userInfo: [
      NSUnderlyingErrorKey: NSError(domain: NSOSStatusErrorDomain, code: -12651)
    ])
  let audio = VideoAudioEncoding(inputRateHz: 8_000, channels: 1)
  let event = try await recordedVideoDiagnostic(
    VideoExportFailure(step: .appendAudio, cause: native, audio: audio), stage: .export)
  #expect(
    event.props["code"]
      == .enumCase("video.export.append_audio.AV_-11861.OSSTATUS_-12651.8000A48B96C1"))
}

@Test(
  "Encoder configuration travels with a real writer failure to the analytics queue",
  arguments: [false, true])
func audioWriterReportsLiveConfiguration(low: Bool) async throws {
  let fixture = try await VideoExportFixture.make(
    .init(frameCount: 30, audioChannelCount: 2, audioSampleRate: 8_000))
  defer { fixture.remove() }
  let asset = AVURLAsset(url: fixture.sourceURL)
  let audioTrack = try #require(try await asset.loadTracks(withMediaType: .audio).first)
  let reader = try AVAssetReader(asset: asset)
  let directory = fixture.directory.appending(path: "destination")
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  let writer = try AVAssetWriter(outputURL: directory.appending(path: "output.mp4"), fileType: .mp4)
  let exporter =
    low ? AVFoundationVideoExporter(low: LowVideoRendition()) : AVFoundationVideoExporter()
  let stream = try await exporter.makeAudioStream(
    track: audioTrack, reader: reader, writer: writer)
  try FileManager.default.removeItem(at: directory)
  do {
    try await AssetWriterCoordinator(reader: reader, writer: writer, streams: [stream]).run()
    Issue.record("Writing to the removed output directory unexpectedly succeeded")
  } catch {
    let event = try await recordedVideoDiagnostic(error, stage: .export)
    guard case .enumCase(let code) = event.props["code"] else {
      Issue.record("Missing writer error code")
      return
    }
    #expect(code.hasPrefix("video.export.start_writer."))
    #expect(code.hasSuffix(low ? ".8000A48B64C1" : ".8000A48B96C2"))
  }
}

@Test("Large native error codes retain their sign and encoder configuration within 64 characters")
func boundedAudioFailureDiagnostic() async throws {
  let native = NSError(domain: "NSItemProviderErrorDomain", code: .min)
  let event = try await recordedVideoDiagnostic(
    VideoExportFailure(
      step: .finishWriter, cause: native,
      audio: VideoAudioEncoding(inputRateHz: 192_000, channels: 2)), stage: .export)
  #expect(
    event.props["code"]
      == .enumCase("video.export.finish_writer.ITE_z-1y2p0ij32e8e8.192000A48B96C2"))
}

@Test("Reader and writer guard rejections keep distinct steps without a native error")
func exportGuardFailureDiagnostics() async throws {
  for step in [
    VideoExportStep.videoReader, .videoWriter, .audioReader, .audioWriter,
    .dimensions, .transform, .audioFormat, .audioLayout,
  ] {
    let failure = VideoExportFailure.rejected(step, "private-secret.mov")
    let event = try await recordedVideoDiagnostic(failure, stage: .export)
    #expect(event.props["code"] == .enumCase("video.export.\(step.rawValue)"))
    #expect(failure.uploadError == .exportFailed("private-secret.mov"))
  }
}

@Test(
  "The upload manager automatically reports one failed track selection after duration validation")
func uploadManagerRecordsExportFailure() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let source = directory.appending(path: "private-secret.caf")
  let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
  do {
    let audio = try AVAudioFile(forWriting: source, settings: format.settings)
    let silence = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 800))
    silence.frameLength = 800
    try audio.write(from: silence)
  }
  let queue = EventQueueStore(directory: directory.appending(path: "events"))
  let core = AnalyticsCore(queue: queue, installCrashCapture: { _, _ in nil })
  let analytics = Analytics(makeCore: { core })
  analytics.configure(
    baseURL: URL(fileURLWithPath: "/"), transport: { _, _ in throw CancellationError() },
    accessTokenProvider: { nil }, privacyNoticeConfirmed: true)
  let repository = InMemoryVideoAttachmentRepository()
  let manager = VideoUploadManager(
    service: MockVideoUploadService(), exporter: AVFoundationVideoExporter(),
    repository: repository,
    filesDirectory: directory.appending(path: "files"), analytics: analytics)
  let record = try await manager.enqueue(sourceURL: source, setLogID: UUID(), studentID: UUID())
  _ = try await waitForStatus(repository, id: record.id, oneOf: [.failed])
  try await waitUntil { await queue.count() > 0 }
  let events = await queue.events()
  try expectPrivateVideoPayloads(events)
  #expect(events.map { $0.props["code"] } == [.enumCase("video.export.select_track")])
}

private func recordedVideoDiagnostic(
  _ error: Error, stage: VideoProcessingStage = .picker
) async throws -> AnalyticsEnvelope {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let queue = EventQueueStore(directory: directory)
  let core = AnalyticsCore(queue: queue, installCrashCapture: { _, _ in nil })
  let analytics = Analytics(makeCore: { core })
  analytics.configure(
    baseURL: URL(fileURLWithPath: "/"), transport: { _, _ in throw CancellationError() },
    accessTokenProvider: { nil }, privacyNoticeConfirmed: true)
  VideoProcessingDiagnostics(analytics: analytics).report(stage, error: error)
  for _ in 0..<100 where await queue.count() < 1 {
    try await Task.sleep(for: .milliseconds(10))
  }
  let events = await queue.events()
  #expect(events.count == 1)
  try expectPrivateVideoPayloads(events)
  return try #require(events.first)
}

private func expectPrivateVideoPayloads(_ events: [AnalyticsEnvelope]) throws {
  for event in events {
    #expect(event.name == .clientError)
    #expect(Set(event.props.keys) == ["domain", "code", "screen"])
    #expect(event.props["domain"] == .enumCase("decode"))
    #expect(event.props["screen"] == .enumCase("today_workout"))
    let data = try JSONEncoder().encode(event.props)
    let encoded = try #require(String(data: data, encoding: .utf8))
    #expect(!encoded.contains("private"))
    #expect(!encoded.contains("secret"))
    guard case .enumCase(let code) = event.props["code"] else {
      Issue.record("Expected a symbolic code")
      continue
    }
    #expect(code.range(of: "^[A-Za-z0-9_.-]{1,64}$", options: .regularExpression) != nil)
  }
}

@Test func videoProcessingDiagnosticsRespectMissingConsent() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let queue = EventQueueStore(directory: directory)
  let core = AnalyticsCore(queue: queue, installCrashCapture: { _, _ in nil })
  let analytics = Analytics(makeCore: { core })
  analytics.configure(
    baseURL: URL(fileURLWithPath: "/"), transport: { _, _ in throw CancellationError() },
    accessTokenProvider: { nil }, privacyNoticeConfirmed: false)
  VideoProcessingDiagnostics(analytics: analytics).report(.picker, code: .noTransferable)
  #expect(!analytics.canCollect)
  #expect(await queue.count() == 0)
  #expect(!FileManager.default.fileExists(atPath: directory.path))
}

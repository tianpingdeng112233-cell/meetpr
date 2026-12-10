import AVFoundation
import Foundation
import Testing
import VideoToolbox

@testable import Analytics
@testable import StudentKit

@Test func unreadableAudioExportsOnlyVideo() async throws {
  let fixture = try await VideoExportFixture.make(
    .init(frameCount: 30, audioChannelCount: 1, audioEncoding: .aac))
  defer { fixture.remove() }
  let source = AVURLAsset(url: fixture.sourceURL)
  #expect(try await source.loadTracks(withMediaType: .audio).count == 1)
  let queue = EventQueueStore(directory: fixture.directory.appending(path: "events"))
  let core = AnalyticsCore(queue: queue, installCrashCapture: { _, _ in nil })
  let analytics = Analytics(makeCore: { core })
  analytics.configure(
    baseURL: URL(fileURLWithPath: "/"), transport: { _, _ in throw CancellationError() },
    accessTokenProvider: { nil }, privacyNoticeConfirmed: false)
  var exporter = AVFoundationVideoExporter()
  // The movie has real audio samples, but its audio format descriptions cannot be read.
  exporter.audioFormats = { _ in [] }
  exporter.diagnostics = VideoProcessingDiagnostics(analytics: analytics)
  try await exporter.exportForUpload(from: fixture.sourceURL, to: fixture.outputURL)
  let result = AVURLAsset(url: fixture.outputURL)
  #expect(try await result.loadTracks(withMediaType: .video).count == 1)
  #expect(try await result.loadTracks(withMediaType: .audio).isEmpty)
  try await waitUntil { await queue.count() > 0 }
  #expect(
    await queue.events().map { $0.props["code"] } == [.enumCase("video.export.AUDIO_OMITTED")])
}

@Test func videoEncoderFailureReportedByAudioAppendKeepsOriginalFailure() async throws {
  let fixture = try await VideoExportFixture.make(
    .init(frameCount: 30, audioChannelCount: 1, audioEncoding: .aac))
  defer { fixture.remove() }
  var exporter = AVFoundationVideoExporter()
  exporter.writeStreams = { reader, writer, streams in
    if streams.contains(where: { $0.input.mediaType == .audio }) {
      throw VideoExportFailure(
        step: .appendAudio,
        cause: NSError(domain: NSOSStatusErrorDomain, code: Int(kVTVideoEncoderMalfunctionErr)))
    }
    try await AssetWriterCoordinator(reader: reader, writer: writer, streams: streams).run()
  }
  do {
    try await exporter.exportForUpload(from: fixture.sourceURL, to: fixture.outputURL)
    Issue.record("A video encoder failure produced a silent movie")
  } catch let failure as VideoExportFailure {
    #expect(failure.step == .appendAudio)
  }
  #expect(!FileManager.default.fileExists(atPath: fixture.outputURL.path))
}

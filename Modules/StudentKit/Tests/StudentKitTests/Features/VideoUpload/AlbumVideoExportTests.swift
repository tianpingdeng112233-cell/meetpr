import AVFoundation
import CoreMedia
import Foundation
import Testing

@testable import StudentKit

@Test("Album export keeps only the largest enabled video track")
func albumExportSelectsMainTrack() async throws {
  let small = try await VideoExportFixture.make(.init(frameCount: 10))
  defer { small.remove() }
  let large = try await VideoExportFixture.make(.init(frameCount: 10, width: 640, height: 360))
  defer { large.remove() }
  let composition = AVMutableComposition()
  for fixture in [small, large] {
    let asset = AVURLAsset(url: fixture.sourceURL)
    let source = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let track = try #require(
      composition.addMutableTrack(
        withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
    )
    try track.insertTimeRange(try await source.load(.timeRange), of: source, at: .zero)
  }
  let combined = small.directory.appending(path: "two-tracks.mov")
  let session = try #require(
    AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)
  )
  session.outputURL = combined
  session.outputFileType = .mov
  await session.export()
  #expect(session.status == .completed)
  let sourceTracks = try await AVURLAsset(url: combined).loadTracks(withMediaType: .video)
  #expect(sourceTracks.count == 2)

  try await AVFoundationVideoExporter().export(from: combined, to: small.outputURL)

  let tracks = try await AVURLAsset(url: small.outputURL).loadTracks(withMediaType: .video)
  #expect(tracks.count == 1)
  let track = try #require(tracks.first)
  #expect(try await track.load(.naturalSize) == CGSize(width: 640, height: 360))
}

@Test("10-bit HLG album source exports H.264 with all three BT.709 color tags")
func albumHDRExportConvertsToSDR() async throws {
  let fixture = try await HDRVideoExportFixture.make()
  defer { fixture.remove() }
  let source = try #require(
    try await AVURLAsset(url: fixture.sourceURL).loadTracks(withMediaType: .video).first)
  let sourceFormat = try #require(try await source.load(.formatDescriptions).first)
  #expect(CMFormatDescriptionGetMediaSubType(sourceFormat) == kCMVideoCodecType_HEVC)
  #expect(
    CMFormatDescriptionGetExtension(
      sourceFormat, extensionKey: kCMFormatDescriptionExtension_TransferFunction)
      as? String == "ITU_R_2100_HLG")

  try await AVFoundationVideoExporter().export(from: fixture.sourceURL, to: fixture.outputURL)

  let track = try #require(
    try await AVURLAsset(url: fixture.outputURL).loadTracks(withMediaType: .video).first)
  let format = try #require(try await track.load(.formatDescriptions).first)
  #expect(CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_H264)
  for key in [
    kCMFormatDescriptionExtension_ColorPrimaries,
    kCMFormatDescriptionExtension_TransferFunction,
    kCMFormatDescriptionExtension_YCbCrMatrix,
  ] {
    #expect(CMFormatDescriptionGetExtension(format, extensionKey: key) as? String == "ITU_R_709_2")
  }
}

// Each case owns two AVAssetWriters and a passthrough export.
@Suite(.serialized) struct AlbumAudioSelectionTests {
  @Test("Trimmed album exports only enabled audio", arguments: [true, false])
  func trimmedAlbumUsesEnabledAudio(hasAudio: Bool) async throws {
    let fixture = try await VideoExportFixture.make(
      .init(frameCount: 30, audioChannelCount: 2, audioSampleRate: 48_000))
    defer { fixture.remove() }
    let movie = try await albumWithDisabledFirstAudio(fixture, enableMono: hasAudio)
    var selection = VideoTrimSelection(sourceDurationSeconds: 1, maxDurationSeconds: 120)
    selection.moveStart(to: 0.13)
    let trimmed = try await PassthroughVideoTrimExporter().export(
      sourceURL: movie, selection: selection)
    defer { try? FileManager.default.removeItem(at: trimmed) }
    let tracks = try await AVURLAsset(url: trimmed).loadTracks(withMediaType: .audio)
    try #require(tracks.count == 2)
    try #require(try await !tracks[0].load(.isEnabled))
    try #require(try await tracks[1].load(.isEnabled) == hasAudio)

    try await AVFoundationVideoExporter().exportForUpload(from: trimmed, to: fixture.outputURL)

    try await checkAudio(in: AVURLAsset(url: fixture.outputURL), hasMono: hasAudio)
  }

  @Test("Multi-video preview uses the same enabled audio as export", arguments: [true, false])
  func albumPreviewUsesEnabledAudio(hasAudio: Bool) async throws {
    let fixture = try await VideoExportFixture.make(
      .init(frameCount: 30, audioChannelCount: 2, audioSampleRate: 48_000))
    defer { fixture.remove() }
    let movie = try await albumWithDisabledFirstAudio(
      fixture, enableMono: hasAudio, multipleVideos: true)
    let source = AVURLAsset(url: movie)
    let videos = try await source.loadTracks(withMediaType: .video)
    try #require(videos.count == 2)
    let main = try #require(try await AVAssetMainVideoTrack.select(from: videos))

    let preview = try await AVAssetMainVideoTrack.previewAsset(
      source: source, mainTrack: main, videoTrackCount: videos.count)

    try await checkAudio(in: preview, hasMono: hasAudio)
  }

  private func checkAudio(in asset: AVAsset, hasMono: Bool) async throws {
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    try #require(tracks.count == (hasMono ? 1 : 0))
    guard let track = tracks.first else { return }
    #expect(try await track.load(.isEnabled))
    let format = try #require(try await track.load(.formatDescriptions).first)
    let audio = try #require(CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee)
    #expect(audio.mChannelsPerFrame == 1)
  }

  private func albumWithDisabledFirstAudio(
    _ fixture: VideoExportFixture, enableMono: Bool, multipleVideos: Bool = false
  ) async throws -> URL {
    let mono = try await VideoExportFixture.make(
      .init(frameCount: 30, audioChannelCount: 1, audioSampleRate: 48_000, audioEncoding: .aac))
    defer { mono.remove() }
    let composition = AVMutableComposition()
    let source = AVURLAsset(url: fixture.sourceURL)
    let audible = AVURLAsset(url: mono.sourceURL)
    let range = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1))
    var inputs = [
      (source, AVMediaType.video, true), (source, .audio, false), (audible, .audio, enableMono),
    ]
    if multipleVideos { inputs.append((source, .video, true)) }
    for (asset, type, enabled) in inputs {
      let track = try #require(try await asset.loadTracks(withMediaType: type).first)
      let copy = try #require(
        composition.addMutableTrack(
          withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid))
      try copy.insertTimeRange(range, of: track, at: .zero)
      copy.isEnabled = enabled
    }
    let movie = fixture.directory.appending(path: "album.mov")
    let session = try #require(
      AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough))
    session.outputURL = movie
    session.outputFileType = .mov
    await session.export()
    try #require(session.status == .completed)
    return movie
  }
}

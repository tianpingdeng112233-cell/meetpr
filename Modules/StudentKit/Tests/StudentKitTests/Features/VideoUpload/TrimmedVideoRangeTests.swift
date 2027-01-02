import AVFoundation
import Foundation
import Testing

@testable import StudentKit

@Test("The upload MP4 contains no hidden frames from outside an album trim")
func trimmedUploadExcludesHiddenFrames() async throws {
  let fixture = try await VideoExportFixture.make(
    .init(frameCount: 30, audioChannelCount: 1, audioEncoding: .aac))
  defer { fixture.remove() }
  // Start between keyframes so the trim needs earlier samples for decoding,
  // regardless of where this device's encoder placed its sync frames.
  let original = AVURLAsset(url: fixture.sourceURL)
  let track = try #require(try await original.loadTracks(withMediaType: .video).first)
  let cursor = try #require(track.makeSampleCursorAtFirstSampleInDecodeOrder())
  while cursor.stepInPresentationOrder(byCount: -1) != 0 { try Task.checkCancellation() }
  try #require(cursor.stepInPresentationOrder(byCount: 6) == 6)
  var start = 6
  while cursor.currentSampleSyncInfo.sampleIsFullSync.boolValue, start < 11 {
    try #require(cursor.stepInPresentationOrder(byCount: 1) == 1)
    start += 1
  }
  try #require(!cursor.currentSampleSyncInfo.sampleIsFullSync.boolValue)
  var range = VideoTrimSelection(
    sourceDurationSeconds: 1,
    maxDurationSeconds: VideoUploadConfiguration.default.maxDurationSeconds)
  range.moveStart(to: Double(start) / 30)
  range.moveEnd(to: Double(start + 18) / 30)
  let input = try await PassthroughVideoTrimExporter().export(
    sourceURL: fixture.sourceURL, selection: range)
  defer { try? FileManager.default.removeItem(at: input) }
  let before = try await compressedSampleFingerprints(at: input, mediaType: .video)
  try #require(before.count > 18)

  try await AVFoundationVideoExporter().exportForUpload(from: input, to: fixture.outputURL)

  let output = AVURLAsset(url: fixture.outputURL)
  let after = try await compressedSampleFingerprints(at: fixture.outputURL, mediaType: .video)
  #expect(after.count == 18)
  #expect(abs(try await output.load(.duration).seconds - 0.6) < 0.04)
  #expect(try await output.loadTracks(withMediaType: .audio).count == 1)
}

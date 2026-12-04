import AVFoundation
import Testing

@testable import StudentKit

@Test @MainActor func trimTimelineKeepsDecodableThumbnailsWhenAudioOutlastsVideo() async throws {
  let fixture = try await VideoExportFixture.make(
    .init(frameCount: 30, audioChannelCount: 1, audioDurationSeconds: 2)
  )
  defer { fixture.remove() }

  let asset = AVURLAsset(url: fixture.sourceURL)
  let duration = try await asset.load(.duration)
  var positions: [Int] = []
  await VideoTrimThumbnailGenerator().generate(
    asset: asset, durationSeconds: duration.seconds, count: 4
  ) { index, _ in
    positions.append(index)
  }

  #expect(positions.starts(with: [0, 1]))
}

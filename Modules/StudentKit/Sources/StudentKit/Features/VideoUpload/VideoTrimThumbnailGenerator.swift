import AVFoundation
import CoreGraphics

struct VideoTrimThumbnailGenerator {
  func generate(
    asset: AVAsset,
    durationSeconds: Double,
    count: Int,
    onThumbnail: @MainActor @Sendable (Int, CGImage) -> Void
  ) async {
    guard durationSeconds.isFinite, durationSeconds > 0, count > 0 else { return }
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 320, height: 180)
    // Each thumbnail can come from anywhere inside its own timeline cell.
    let cellDuration = durationSeconds / Double(count)
    let tolerance = CMTime(seconds: cellDuration / 2, preferredTimescale: 600)
    generator.requestedTimeToleranceBefore = tolerance
    generator.requestedTimeToleranceAfter = tolerance

    for index in 0..<count {
      guard !Task.isCancelled else { return }
      let time = CMTime(seconds: cellDuration * (Double(index) + 0.5), preferredTimescale: 600)
      guard let result = try? await generator.image(at: time) else { continue }
      await onThumbnail(index, result.image)
    }
  }
}

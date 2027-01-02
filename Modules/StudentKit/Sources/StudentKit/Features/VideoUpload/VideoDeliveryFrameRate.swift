import AVFoundation
import Foundation

enum VideoDeliveryFrameRate: String, Sendable {
  case thirty = "30"
  case sixty = "60"
  case other, unknown

  static func bucket(_ rate: Double) -> Self {
    guard rate.isFinite, rate > 0 else { return .unknown }
    switch rate {
    case 27...33: return .thirty
    case 54...66: return .sixty
    default: return .other
    }
  }

  static func read(from url: URL) async -> Self {
    do {
      let asset = AVURLAsset(url: url)
      let tracks = try await asset.loadTracks(withMediaType: .video)
      try Task.checkCancellation()
      guard let track = try await AVAssetMainVideoTrack.select(from: tracks) else {
        return .unknown
      }
      try Task.checkCancellation()
      return bucket(Double(try await track.load(.nominalFrameRate)))
    } catch {
      return .unknown
    }
  }
}

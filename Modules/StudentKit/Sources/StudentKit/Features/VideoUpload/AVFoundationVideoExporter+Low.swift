import AVFoundation
import Foundation

enum LowVideoExportError: Error { case frameRateUnavailable }

extension AVFoundationVideoExporter {
  func validateLowCadence(at destinationURL: URL, source: AVAssetTrack) async throws {
    if let low {
      let output = AVURLAsset(url: destinationURL)
      guard let track = try await output.loadTracks(withMediaType: .video).first else {
        throw LowVideoExportError.frameRateUnavailable
      }
      let rate = try await track.load(.nominalFrameRate)
      let inputRate = try await source.load(.nominalFrameRate)
      guard rate > 0, rate <= Float(low.frameRate) + 0.01,
        inputRate <= Float(low.frameRate) || abs(rate - Float(low.frameRate)) < 0.05
      else { throw LowVideoExportError.frameRateUnavailable }
    }
  }

  func videoReader(track: AVAssetTrack, settings: [String: Any], size: CGSize)
    async throws -> AVAssetReaderOutput
  {
    if let low, try await low.requiresFrameConversion(source: track.load(.nominalFrameRate)) {
      let composition = AVMutableVideoComposition()
      composition.renderSize = size
      composition.frameDuration = CMTime(value: 1, timescale: low.frameRate)
      let instruction = AVMutableVideoCompositionInstruction()
      instruction.timeRange = try await track.load(.timeRange)
      instruction.layerInstructions = [AVMutableVideoCompositionLayerInstruction(assetTrack: track)]
      composition.instructions = [instruction]
      let output = AVAssetReaderVideoCompositionOutput(
        videoTracks: [track], videoSettings: settings)
      output.videoComposition = composition
      return output
    }
    return AVAssetReaderTrackOutput(track: track, outputSettings: settings)
  }
}

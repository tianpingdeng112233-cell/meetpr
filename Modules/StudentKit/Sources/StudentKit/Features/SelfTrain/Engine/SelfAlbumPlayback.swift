import AVFoundation
import Photos

enum SelfVideoFailure: Error { case needAccess, gone, retry }

extension SelfAlbum {
  static func unavailable(_ status: PHAuthorizationStatus) -> SelfVideoFailure {
    status == .authorized ? .gone : .needAccess
  }

  static func playerItem(_ identifier: String, seed: SelfTrainSeed.Video?) async throws
    -> AVPlayerItem
  {
    if let seed {
      switch seed {
      case .movie(let url): return AVPlayerItem(url: url)
      case .missing: throw SelfVideoFailure.gone
      }
    }
    var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    if status == .notDetermined {
      status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }
    try Task.checkCancellation()
    guard status == .authorized || status == .limited else { throw SelfVideoFailure.needAccess }
    let assets = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil)
    guard let asset = assets.firstObject else { throw unavailable(status) }

    let options = PHVideoRequestOptions()
    options.isNetworkAccessAllowed = true
    // Download the whole clip first. A streamed item can stall mid-set with no failure to report.
    options.deliveryMode = .highQualityFormat
    let manager = PHImageManager.default()
    let stream = AsyncStream<AVAsset> { continuation in
      let request = manager.requestAVAsset(forVideo: asset, options: options) { movie, _, info in
        if let movie, info?[PHImageErrorKey] == nil {
          // Photos hands over a finished asset and keeps no reference that mutates it.
          nonisolated(unsafe) let ready = movie
          continuation.yield(ready)
        }
        continuation.finish()
      }
      continuation.onTermination = { reason in
        if case .cancelled = reason { PHImageManager.default().cancelImageRequest(request) }
      }
    }
    for await movie in stream { return AVPlayerItem(asset: movie) }
    throw SelfVideoFailure.retry
  }
}

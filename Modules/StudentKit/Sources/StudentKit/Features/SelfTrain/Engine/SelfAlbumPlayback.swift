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
    let manager = PHImageManager.default()
    let stream = AsyncStream<AVPlayerItem> { continuation in
      let request = manager.requestPlayerItem(forVideo: asset, options: options) { item, info in
        if let item, info?[PHImageErrorKey] == nil { continuation.yield(item) }
        continuation.finish()
      }
      continuation.onTermination = { reason in
        if case .cancelled = reason { PHImageManager.default().cancelImageRequest(request) }
      }
    }
    for await item in stream { return item }
    throw SelfVideoFailure.retry
  }
}

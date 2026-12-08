#if os(iOS)
  import Foundation
  import Photos

  enum VideoBadgePhotoLibrary {
    static func save(_ url: URL) async throws {
      let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
      guard status == .authorized || status == .limited else {
        throw VideoBadgePhotoLibraryError.permissionDenied
      }
      do {
        try await PHPhotoLibrary.shared().performChanges {
          PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
        }
      } catch {
        throw VideoBadgePhotoLibraryError.saveFailed
      }
    }
  }

  enum VideoBadgePhotoLibraryError: Error, Equatable, Sendable {
    case permissionDenied
    case saveFailed
  }
#endif

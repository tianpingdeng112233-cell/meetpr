#if os(iOS)
  import AVFoundation
  import Photos
  import UIKit
  import UserNotifications

  public enum AppPermission: String, CaseIterable, Sendable {
    case camera, microphone, photos, notifications

    public var state: PermissionState {
      get async {
        switch self {
        case .camera, .microphone:
          switch AVCaptureDevice.authorizationStatus(for: self == .camera ? .video : .audio) {
          case .authorized: return .allowed
          case .notDetermined: return .undetermined
          default: return .denied
          }
        case .photos:
          switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
          case .limited, .authorized: return .allowed
          case .notDetermined: return .undetermined
          default: return .denied
          }
        case .notifications:
          switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
          {
          case .authorized, .ephemeral, .provisional: return .allowed
          case .notDetermined: return .undetermined
          default: return .denied
          }
        }
      }
    }

    fileprivate func request() async -> Bool {
      switch self {
      case .camera, .microphone:
        return await AVCaptureDevice.requestAccess(for: self == .camera ? .video : .audio)
      case .photos:
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        return status == .authorized || status == .limited
      case .notifications:
        return
          (try? await UNUserNotificationCenter.current().requestAuthorization(options: [
            .alert, .sound, .badge,
          ])) == true
      }
    }
  }

  extension PermissionNotice {
    private var permissions: [AppPermission] {
      switch self {
      case .record: [.camera, .microphone]
      case .chatPhoto: [.camera]
      case .album: [.photos]
      case .upload, .reminder: [.notifications]
      }
    }

    /// nil means the initiating action should be abandoned. false selects its existing denial UI.
    @MainActor public func authorize(using prompt: PermissionNoticePrompt) async -> Bool? {
      var states: [PermissionState] = []
      for permission in permissions { states.append(await permission.state) }
      switch decision(
        for: states, uploadNoticeShown: self == .upload && PermissionNoticePrompt.hasShownUpload)
      {
      case .proceed: return !states.contains(.undetermined)
      case .denied: return false
      case .sheet:
        guard UIApplication.shared.applicationState == .active, await prompt.explain(self),
          UIApplication.shared.applicationState == .active, !Task.isCancelled
        else { return nil }
        for permission in permissions {
          switch await permission.state {
          case .allowed: continue
          case .denied: return false
          case .undetermined:
            guard await permission.request() else { return false }
          }
        }
        return true
      }
    }
  }
#endif

#if os(iOS)
  import UIKit
  extension CameraRecorderView {
    func openSettings() {
      if let url = URL(string: UIApplication.openSettingsURLString) {
        UIApplication.shared.open(url)
      }
    }

  }
#endif

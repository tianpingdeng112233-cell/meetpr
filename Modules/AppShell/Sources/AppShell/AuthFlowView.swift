import DesignSystem
import Networking
import SwiftUI

@available(iOS 17.0, macOS 14.0, *)
public struct AuthFlowView: View {
  @Environment(\.openURL) private var openURL
  @Binding private var showsSuspensionNotice: Bool
  private let buildTrack: MeetPRBuildTrack

  public init(
    buildTrack: MeetPRBuildTrack = BuildConfig.buildTrack,
    showsSuspensionNotice: Binding<Bool> = .constant(false)
  ) {
    _showsSuspensionNotice = showsSuspensionNotice
    self.buildTrack = buildTrack
  }

  public var body: some View {
    NavigationStack {
      switch buildTrack {
      case .china:
        GlobalLoginView(buildTrack: .china)
      case .global:
        GlobalLoginView()
      }
    }
    .buttonStyle(PressScaleButtonStyle())
    .accountNotice(isPresented: $showsSuspensionNotice) {
      SuspensionNotice(isPresented: $showsSuspensionNotice, openURL: { openURL($0) })
    }
  }
}

struct SuspensionNotice: View {
  @Binding var isPresented: Bool
  let openURL: (URL) -> Void

  var body: some View {
    AccountNotice(
      title: AppShellStrings.accountSuspended, message: AppShellStrings.suspensionContact,
      confirm: AppShellStrings.leaveMessage, cancel: AppShellStrings.acknowledge
    ) { leaveMessage in
      isPresented = false
      if leaveMessage, let url = URL(string: "https://meetpr.cn/support/") {
        openURL(url)
      }
    }
  }
}

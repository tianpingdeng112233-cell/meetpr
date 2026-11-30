import DesignSystem
import Networking
import SwiftUI

@available(iOS 17.0, macOS 14.0, *)
public struct AuthFlowView: View {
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
    .accountNotice(
      isPresented: $showsSuspensionNotice, title: AppShellStrings.accountSuspended,
      message: AppShellStrings.suspensionContact, confirm: AppShellStrings.acknowledge)
  }
}

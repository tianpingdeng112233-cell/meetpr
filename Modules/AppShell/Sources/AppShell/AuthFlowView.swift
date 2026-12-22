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
      SuspensionNotice(
        isPresented: $showsSuspensionNotice, buildTrack: buildTrack, openURL: { openURL($0) })
    }
  }
}

struct SuspensionNotice: View {
  @Binding var isPresented: Bool
  let buildTrack: MeetPRBuildTrack
  let openURL: (URL) -> Void
  var message = AppShellStrings.suspensionContact

  private static let supportAddress = "meetpr.cn/support/"
  private var supportURL: URL { LegalLinks.support(for: buildTrack) }

  var body: some View {
    var contact = AttributedString(message)
    if let range = contact.range(of: Self.supportAddress) {
      typealias Style = AttributeScopes.SwiftUIAttributes
      contact[range][AttributeScopes.FoundationAttributes.LinkAttribute.self] = supportURL
      contact[range][Style.ForegroundColorAttribute.self] = Color.MeetPR.goldText
      contact[range][Style.UnderlineStyleAttribute.self] = .single
    }
    return AccountNotice(
      title: AppShellStrings.accountSuspended, message: Text(contact),
      confirm: AppShellStrings.leaveMessage, cancel: AppShellStrings.acknowledge,
      dismiss: dismiss
    )
    .environment(
      \.openURL,
      OpenURLAction { _ in
        dismiss(leaveMessage: true)
        return .handled
      })
  }

  private func dismiss(leaveMessage: Bool) {
    isPresented = false
    if leaveMessage { openURL(supportURL) }
  }
}

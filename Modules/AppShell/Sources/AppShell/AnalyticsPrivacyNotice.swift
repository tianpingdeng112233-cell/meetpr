import DesignSystem
import Foundation
import Networking
import SwiftUI

@available(iOS 17.0, macOS 14.0, *)
struct AnalyticsPrivacyNotice: View {
  var buildTrack: MeetPRBuildTrack = BuildConfig.buildTrack
  let onConfirm: () -> Void
  let onDecline: () -> Void

  @State private var titleHeight: CGFloat = 0
  @State private var bodyHeight: CGFloat = 0
  @State private var footerHeight: CGFloat = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      Text(AppShellStrings.analyticsPrivacyTitle)
        .font(.title2.bold())
        .foregroundStyle(Color.MeetPR.fgPrimary)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) {
          $0.size.height
        } action: {
          titleHeight = $0
        }
      ScrollView {
        Text(AppShellStrings.analyticsPrivacyBody(for: buildTrack))
          .font(.body)
          .foregroundStyle(Color.MeetPR.fgSecondary)
          .lineLimit(nil)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .onGeometryChange(for: CGFloat.self) {
            $0.size.height
          } action: {
            bodyHeight = $0
          }
      }
      .frame(maxHeight: bodyHeight > 0 ? bodyHeight : nil)
      VStack(alignment: .leading, spacing: 20) {
        HStack(spacing: 20) {
          Link(
            AppShellStrings.privacyPolicy,
            destination: buildTrack == .china
              ? LegalLinks.privacy(for: .china) : Self.globalPrivacyURL
          )
          Link(AppShellStrings.serviceTerms, destination: LegalLinks.terms(for: buildTrack))
        }
        .inAppWebLinks()
        HStack(spacing: 16) {
          Button(AppShellStrings.analyticsDecline, action: onDecline)
            .buttonStyle(.bordered)
            .accessibilityIdentifier("analytics.notice.decline")
          Spacer(minLength: 0)
          Button(AppShellStrings.analyticsAgree, action: onConfirm)
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("analytics.notice.agree")
        }
        .controlSize(.large)
      }
      .fixedSize(horizontal: false, vertical: true)
      .onGeometryChange(for: CGFloat.self) {
        $0.size.height
      } action: {
        footerHeight = $0
      }
    }
    .padding(24)
    .background(Color.MeetPR.bg)
    // Preserve the existing 24pt insets and 20pt gaps; the sheet caps this ideal height
    // to the available screen, leaving only the body scrollable on smaller screens.
    .presentationDetents([
      bodyHeight > 0 ? .height(titleHeight + bodyHeight + footerHeight + 88) : .large
    ])
  }

  static var privacyPolicyURL: URL {
    BuildConfig.buildTrack == .china ? LegalLinks.privacy(for: .china) : globalPrivacyURL
  }

  private static let globalPrivacyURL =
    URL(string: "https://meetpr.app/privacy") ?? URL(fileURLWithPath: "/")
}

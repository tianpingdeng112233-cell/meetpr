import Analytics
import Foundation
import Networking
import StudentKit
import SwiftUI

@available(iOS 17.0, macOS 14.0, *)
struct AnalyticsRootModifier: ViewModifier {
  let session: Session
  let mode: AnalyticsMode

  @Environment(\.scenePhase) private var scenePhase
  @State private var didConfigure = false
  @Environment(\.isLaunchSplashVisible) private var splashVisible
  @State private var showingNotice = false
  @State private var noticeDismissed = true

  private var needsNotice: Bool {
    guard session.hasBootstrapped else { return false }
    return shouldShowPrivacyNotice(
      authenticated: RootView.isAuthenticated(session.state),
      accepted: session.privacyConsent.accepted,
      demo: mode == .disabled
    )
  }

  func shouldShowSheet(splashVisible: Bool) -> Bool {
    needsNotice && !splashVisible
  }

  func body(content: Content) -> some View {
    content
      .environment(
        \.isStudentPresentationBlocked,
        needsNotice || !noticeDismissed || FrictionFeedbackController.shared.pendingPrompt != nil
      )
      .onChange(of: shouldShowSheet(splashVisible: splashVisible), initial: true) { _, present in
        if present { noticeDismissed = false }
        showingNotice = present
      }
      .sheet(isPresented: $showingNotice, onDismiss: noticeDidDismiss) {
        AnalyticsPrivacyNotice {
          session.privacyConsent.confirm()
          showingNotice = false
        }
        .interactiveDismissDisabled()
      }
      .task {
        guard !didConfigure else { return }
        didConfigure = true
        Analytics.shared.configure(
          baseURL: BuildConfig.backendBaseURL,
          transport: { request, body in
            try await URLSession.shared.upload(for: request, from: body)
          },
          accessTokenProvider: { await session.analyticsAccessToken() },
          mode: mode,
          privacyNoticeConfirmed: session.privacyConsent.accepted
        )
        Analytics.shared.track(.appOpen, props: ["cold": .bool(true)])
      }
      .onChange(of: scenePhase) { _, phase in
        switch phase {
        case .background:
          Analytics.shared.didEnterBackground()
        case .active:
          Analytics.shared.willEnterForeground()
        case .inactive:
          break
        @unknown default:
          break
        }
      }
  }

  private func noticeDidDismiss() { noticeDismissed = true }

  private static let acceptedVersionKey = "meetpr.analytics.privacy_notice_accepted_version"
  // 隐私政策 v2.2 生效日（meetpr-site#21）；已于 2026-12-12 部署生效；若再改版须同步改这里与安卓 src/analytics/legal.ts
  private static let currentNoticeVersion = "2026-12-12"

  static func acceptCurrentNotice(defaults: UserDefaults = .standard) {
    defaults.set(currentNoticeVersion, forKey: acceptedVersionKey)
  }

  static func shouldShowNotice(mode: AnalyticsMode, defaults: UserDefaults = .standard) -> Bool {
    guard case .live = mode else { return false }
    return defaults.string(forKey: acceptedVersionKey) != currentNoticeVersion
  }
}

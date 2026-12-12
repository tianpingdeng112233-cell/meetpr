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

  func body(content: Content) -> some View {
    content
      .environment(
        \.isStudentPresentationBlocked,
        needsNotice || !noticeDismissed || FrictionFeedbackController.shared.pendingPrompt != nil
      )
      .onChange(of: needsNotice && !splashVisible, initial: true) { _, present in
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
}

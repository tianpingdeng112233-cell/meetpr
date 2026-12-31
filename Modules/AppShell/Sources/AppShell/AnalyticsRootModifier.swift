import Analytics
import CryptoKit
import Foundation
import Networking
import StudentKit
import SwiftUI

@available(iOS 17.0, macOS 14.0, *)
struct AnalyticsRootModifier: ViewModifier {
  // Privacy policy v2.4 effective date, shared with Android CN26 LEGAL_VERSION.
  nonisolated static let currentNoticeVersion = "2026-12-15"

  let session: Session
  let mode: AnalyticsMode

  @Environment(\.scenePhase) private var scenePhase
  @State private var didConfigure = false
  @Environment(\.isLaunchSplashVisible) private var splashVisible
  @State private var showingNotice = false
  @State private var noticeDismissed = true

  private var needsNotice: Bool {
    guard session.hasBootstrapped else { return false }
    return session.privacyConsent.shouldPrompt(
      authenticated: RootView.isAuthenticated(session.state), demo: mode == .disabled)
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
        if present {
          if BuildConfig.buildTrack == .china { PhoneAccount.privacyPresented() }
          noticeDismissed = false
        }
        showingNotice = present
      }
      .sheet(isPresented: $showingNotice, onDismiss: noticeDidDismiss) {
        AnalyticsPrivacyNotice(
          onConfirm: { decide(true) },
          onDecline: { decide(false) }
        )
        .interactiveDismissDisabled()
      }
      .task { observeIdentity() }
      .onChange(of: scenePhase) { _, phase in
        switch phase {
        case .background:
          if BuildConfig.buildTrack == .china, RootView.isAuthenticated(session.state) {
            PhoneAccount.backgrounded()
          }
          Analytics.shared.didEnterBackground()
        case .active:
          if !session.privacyConsent.accepted {
            Analytics.shared.stopCollection()
            if shouldShowSheet(splashVisible: splashVisible) { showingNotice = true }
          } else {
            Analytics.shared.willEnterForeground()
          }
        case .inactive:
          break
        @unknown default:
          break
        }
      }
  }

  private func observeIdentity() {
    guard !didConfigure else { return }
    didConfigure = true
    guard case .live = mode else { return }
    Self.observeIdentity(session: session, analytics: .shared) { request, body in
      try await URLSession.shared.upload(for: request, from: body)
    }
  }

  @MainActor static func observeIdentity(
    session: Session, analytics: Analytics, transport: @escaping EventTransport
  ) {
    // Withdrawal may have been interrupted between clearing consent and erasing the queue.
    // Never reopen the old owner on fresh consent, even if file removal failed.
    let consentedAtLaunch = session.privacyConsent.accepted
    if !session.privacyConsent.hasStoredDecision {
      analytics.stopCollection(discardPending: true)
    }
    let coldOpen = AnalyticsColdOpen(consented: consentedAtLaunch)
    session.analyticsIdentityChanged = { [weak session] in
      guard let session else { return }
      Self.configureAnalytics(
        session, analytics: analytics, transport: transport,
        resume: consentedAtLaunch && session.restoredLogin)
      if coldOpen.claim(ready: analytics.canCollect, restoredLogin: session.restoredLogin) {
        analytics.track(.appOpen, props: ["cold": .bool(true)])
      }
    }
    if session.hasBootstrapped || session.state != .anonymous {
      session.analyticsIdentityChanged?()
    }
  }

  private func decide(_ accepted: Bool) {
    Self.applyDecision(accepted, session: session)
    showingNotice = false
  }

  private func noticeDidDismiss() { noticeDismissed = true }

  static func applyDecision(_ accepted: Bool, session: Session) {
    guard RootView.isAuthenticated(session.state) else { return }
    if accepted { session.privacyConsent.confirm() } else { session.privacyConsent.decline() }
    session.analyticsIdentityChanged?()
  }

  @MainActor private static func configureAnalytics(
    _ session: Session, analytics: Analytics, transport: @escaping EventTransport, resume: Bool
  ) {
    analytics.stopCollection()
    FrictionFeedbackController.shared.beginSession()
    let consent = session.privacyConsent
    guard consent.accepted, let defaults = consent.defaults else { return }
    let account: UUID?
    switch session.state {
    case .authenticating: return
    case .authenticated(let user): account = user.id
    case .anonymous: account = nil
    }
    let generation = session.currentSessionGeneration()
    let owner = AnalyticsLogin.owner(
      user: account, environment: BuildConfig.backendBaseURL, policy: consent.version,
      resume: resume, defaults: defaults)
    analytics.configure(
      baseURL: BuildConfig.backendBaseURL,
      transport: transport,
      accessTokenProvider: { [weak session] in
        await session?.analyticsAccessToken(generation: generation, userID: account)
      }, privacyNoticeConfirmed: true, owner: owner, account: account,
      requiresAccount: account != nil,
      stillConsented: consent.stillConsented)
  }
}

enum AnalyticsLogin {
  static func owner(
    user: UUID?, environment: URL, policy: String, resume: Bool, defaults: UserDefaults = .standard
  )
    -> UUID
  {
    let source = [environment.absoluteString, policy, user?.uuidString ?? "anonymous"].joined(
      separator: "|")
    let key =
      "meetpr.analytics.127." + Data(SHA256.hash(data: Data(source.utf8))).base64EncodedString()
    if resume, let stored = defaults.string(forKey: key), let owner = UUID(uuidString: stored) {
      return owner
    }
    let owner = UUID()
    defaults.set(owner.uuidString, forKey: key)
    return owner
  }
}

final class AnalyticsColdOpen {
  private var pending: Bool
  init(consented: Bool) { pending = consented }
  func claim(ready: Bool, restoredLogin: Bool) -> Bool {
    // Never carry an unresolved launch into a later interactive login.
    guard restoredLogin else {
      pending = false
      return false
    }
    guard ready, pending else { return false }
    pending = false
    return true
  }
}

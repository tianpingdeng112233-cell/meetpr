import Analytics
import CryptoKit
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
  @State private var showingNotice: Bool
  @State private var noticeDismissed: Bool

  init(session: Session, mode: AnalyticsMode) {
    self.session = session
    self.mode = mode
    let needsNotice = Self.shouldShowNotice(mode: mode)
    _showingNotice = State(initialValue: needsNotice)
    _noticeDismissed = State(initialValue: !needsNotice)
  }

  func body(content: Content) -> some View {
    content
      .environment(
        \.isStudentPresentationBlocked,
        showingNotice || !noticeDismissed || FrictionFeedbackController.shared.pendingPrompt != nil
      )
      .sheet(isPresented: $showingNotice, onDismiss: noticeDidDismiss) {
        AnalyticsPrivacyNotice(
          onConfirm: { decide(true) },
          onDecline: { decide(false) }
        )
        .interactiveDismissDisabled()
      }
      .task {
        guard !didConfigure else { return }
        didConfigure = true
        guard case .live = mode else { return }
        let coldOpen = AnalyticsColdOpen(consented: !showingNotice && Self.consented)
        session.analyticsIdentityChanged = { [weak session] in
          guard let session else { return }
          Self.configureAnalytics(session)
          if coldOpen.claim(ready: Analytics.shared.canCollect) {
            Analytics.shared.track(.appOpen, props: ["cold": .bool(true)])
          }
        }
        if session.hasBootstrapped || session.state != .anonymous {
          session.analyticsIdentityChanged?()
        }
      }
      .onChange(of: scenePhase) { _, phase in
        switch phase {
        case .background:
          Analytics.shared.didEnterBackground()
        case .active:
          if !Self.consented {
            Analytics.shared.stopCollection()
            showingNotice = Self.shouldShowNotice(mode: mode)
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

  private func decide(_ accepted: Bool) {
    Self.recordDecision(accepted)
    if accepted { activate() } else { Analytics.shared.stopCollection() }
    showingNotice = false
  }

  private func noticeDidDismiss() { noticeDismissed = true }

  private func activate() {
    guard case .live = mode else { return }
    Self.configureAnalytics(session)
  }

  // Acknowledgement for the previous queue-before-consent implementation is insufficient.
  private nonisolated static let noticeKey = "meetpr.analytics.notice.version"
  private nonisolated static let noticeVersion = "2.3"
  private nonisolated static let declinedVersion = "declined:" + noticeVersion
  nonisolated static func needsDecision(_ version: String?) -> Bool {
    version != noticeVersion && version != declinedVersion
  }
  nonisolated static func accepts(_ version: String?, live: Bool) -> Bool {
    live && version == noticeVersion
  }
  nonisolated static var consented: Bool {
    accepts(UserDefaults.standard.string(forKey: noticeKey), live: true)
  }

  @MainActor private static func configureAnalytics(_ session: Session) {
    let analytics = Analytics.shared
    analytics.stopCollection()
    FrictionFeedbackController.shared.beginSession()
    guard consented else { return }
    let account: UUID?
    switch session.state {
    case .authenticating: return
    case .authenticated(let user): account = user.id
    case .anonymous: account = nil
    }
    let generation = session.currentSessionGeneration()
    let owner = AnalyticsLogin.owner(
      user: account, environment: BuildConfig.backendBaseURL, policy: noticeVersion,
      resume: session.restoredLogin)
    analytics.configure(
      baseURL: BuildConfig.backendBaseURL,
      transport: { request, body in try await URLSession.shared.upload(for: request, from: body) },
      accessTokenProvider: { [weak session] in
        await session?.analyticsAccessToken(generation: generation, userID: account)
      }, privacyNoticeConfirmed: true, owner: owner, account: account,
      requiresAccount: account != nil,
      stillConsented: { Self.consented })
  }

  static func recordDecision(_ accepted: Bool, defaults: UserDefaults = .standard) {
    defaults.set(accepted ? noticeVersion : declinedVersion, forKey: noticeKey)
  }

  static func shouldShowNotice(mode: AnalyticsMode, defaults: UserDefaults = .standard) -> Bool {
    guard case .live = mode else { return false }
    return needsDecision(defaults.string(forKey: noticeKey))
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
  func claim(ready: Bool) -> Bool {
    guard ready, pending else { return false }
    pending = false
    return true
  }
}

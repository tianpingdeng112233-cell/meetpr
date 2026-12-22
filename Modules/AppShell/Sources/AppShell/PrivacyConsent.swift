import Analytics
import Foundation

func shouldShowPrivacyNotice(
  authenticated: Bool, decision: String?, demo: Bool,
  version: String = AnalyticsRootModifier.currentNoticeVersion
) -> Bool {
  authenticated && !demo && PrivacyConsent.needsDecision(decision, version: version)
}

struct PrivacyConsent: Sendable {
  private let suiteName: String?
  let version: String

  // Keep the versioned key used by login. A refusal suppresses only this revision's prompt.
  private static let versionKey = "meetpr.analytics.privacy_notice_accepted_version"

  init(
    suiteName: String? = nil, version: String = AnalyticsRootModifier.currentNoticeVersion
  ) {
    self.suiteName = suiteName
    self.version = version
  }

  // Capture the same suite and version in the asynchronous sender. Read the decision
  // again for each operation so an existing permit also observes later withdrawal.
  var defaults: UserDefaults? {
    if let suiteName { return UserDefaults(suiteName: suiteName) }
    return .standard
  }

  var stillConsented: @Sendable () -> Bool { { self.accepted } }

  static func needsDecision(
    _ stored: String?, version: String = AnalyticsRootModifier.currentNoticeVersion
  ) -> Bool {
    stored != version && stored != "declined:" + version
  }

  static func accepts(
    _ stored: String?, live: Bool, version: String = AnalyticsRootModifier.currentNoticeVersion
  ) -> Bool {
    live && stored == version
  }

  private var stored: String? { defaults?.string(forKey: Self.versionKey) }
  var hasStoredDecision: Bool { stored != nil }
  var accepted: Bool { Self.accepts(stored, live: true, version: version) }

  func shouldPrompt(authenticated: Bool, demo: Bool) -> Bool {
    shouldShowPrivacyNotice(
      authenticated: authenticated, decision: stored, demo: demo, version: version)
  }

  func confirm() {
    defaults?.set(version, forKey: Self.versionKey)
  }

  func decline() {
    defaults?.set("declined:" + version, forKey: Self.versionKey)
  }

  func withdraw() {
    defaults?.removeObject(forKey: Self.versionKey)
    defaults?.removeObject(forKey: "meetpr.analytics.privacy_notice_confirmed")
  }
}

extension Session {
  func withdrawPrivacyConsent(analytics: Analytics = .shared) async {
    // A confirmed withdrawal stands even if session expiry reached logout first.
    // Keep this synchronous until logout has left the authenticated state.
    privacyConsent.withdraw()
    analytics.stopCollection(discardPending: true)
    guard case .authenticated = state else { return }
    await logout()
  }
}

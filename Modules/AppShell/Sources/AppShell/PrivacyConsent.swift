import Foundation

func shouldShowPrivacyNotice(authenticated: Bool, decision: String?, demo: Bool) -> Bool {
  authenticated && !demo && PrivacyConsent.needsDecision(decision)
}

struct PrivacyConsent {
  var defaults: UserDefaults = .standard

  // Keep the versioned key used by login. A refusal suppresses only this revision's prompt.
  private static let versionKey = "meetpr.analytics.privacy_notice_accepted_version"
  static let version = "2026-12-14"
  private static let declinedVersion = "declined:" + version

  static func needsDecision(_ stored: String?) -> Bool {
    stored != version && stored != declinedVersion
  }

  static func accepts(_ stored: String?, live: Bool) -> Bool {
    live && stored == version
  }

  private var stored: String? { defaults.string(forKey: Self.versionKey) }
  var accepted: Bool { Self.accepts(stored, live: true) }

  func shouldPrompt(authenticated: Bool, demo: Bool) -> Bool {
    shouldShowPrivacyNotice(authenticated: authenticated, decision: stored, demo: demo)
  }

  func confirm() {
    defaults.set(Self.version, forKey: Self.versionKey)
  }

  func decline() {
    defaults.set(Self.declinedVersion, forKey: Self.versionKey)
  }
}

import Analytics
import Foundation

func shouldShowPrivacyNotice(authenticated: Bool, accepted: Bool, demo: Bool) -> Bool {
  authenticated && !accepted && !demo
}

@MainActor
struct PrivacyConsent {
  private static let key = "meetpr.analytics.privacy_notice_confirmed"
  var defaults: UserDefaults = .standard
  var openGate: () -> Void = { Analytics.shared.confirmPrivacyNotice() }

  var accepted: Bool { defaults.bool(forKey: Self.key) }

  func confirm() {
    defaults.set(true, forKey: Self.key)
    openGate()
  }
}

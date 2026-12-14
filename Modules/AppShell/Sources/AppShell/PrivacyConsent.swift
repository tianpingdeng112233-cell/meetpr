import Analytics
import Foundation

func shouldShowPrivacyNotice(authenticated: Bool, accepted: Bool, demo: Bool) -> Bool {
  authenticated && !accepted && !demo
}

@MainActor
struct PrivacyConsent {
  var defaults: UserDefaults = .standard
  var openGate: () -> Void = { Analytics.shared.confirmPrivacyNotice() }

  // Consent depends on the stored version even when the login screen suppresses the sheet.
  var accepted: Bool {
    !AnalyticsRootModifier.shouldShowNotice(mode: .live, defaults: defaults)
  }

  func confirm() {
    AnalyticsRootModifier.acceptCurrentNotice(defaults: defaults)
    openGate()
  }
}

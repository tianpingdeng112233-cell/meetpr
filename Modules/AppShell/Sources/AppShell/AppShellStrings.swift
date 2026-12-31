import Foundation
import Networking

enum AppShellStrings {
  static let passwordInputHint = localized("appShell.auth.passwordInputHint")
  static let hidePassword = localized("appShell.auth.hidePassword")
  static let showPassword = localized("appShell.auth.showPassword")
  static let serviceTerms = String(localized: "auth.serviceTerms", bundle: .module)
  static let privacyPolicy = localized("appShell.privacy.policy")
  static let analyticsAgree = localized("appShell.privacy.analytics.agree")
  static let analyticsDecline = localized("appShell.privacy.analytics.decline")
  static let analyticsPrivacyTitle = localized("appShell.privacy.analytics.title")
  static func analyticsPrivacyBodyKey(for track: MeetPRBuildTrack) -> String {
    switch track {
    case .china: "appShell.privacy.analytics.body"
    case .global: "appShell.privacy.analytics.body.global"
    }
  }

  static func analyticsPrivacyBody(for track: MeetPRBuildTrack) -> String {
    localized(String.LocalizationValue(analyticsPrivacyBodyKey(for: track)))
  }

  static let accountSuspended = localized("appShell.accountSuspended")
  static let suspensionContact = localized("appShell.suspensionContact")
  static let leaveMessage = localized("appShell.leaveMessage")
  static let acknowledge = localized("appShell.acknowledge")
  static let demoCoach = localized("appShell.demo.coach")
  static let demoStudent = localized("appShell.demo.student")

  private static func localized(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .module)
  }
}

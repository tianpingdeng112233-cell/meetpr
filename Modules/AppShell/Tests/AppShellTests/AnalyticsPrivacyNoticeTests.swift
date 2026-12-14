import Foundation
import Networking
import Testing
import ViewInspector

@testable import AppShell

@MainActor
@Test(arguments: [MeetPRBuildTrack.china, .global])
func analyticsPrivacyBodyScrollsWithoutTruncationAndKeepsActionsOutside(track: MeetPRBuildTrack)
  throws
{
  var confirmations = 0
  var declines = 0
  let inspected = try AnalyticsPrivacyNotice(
    buildTrack: track, onConfirm: { confirmations += 1 }, onDecline: { declines += 1 }
  ).inspect()
  let scroll = try inspected.find(ViewType.ScrollView.self)
  let body = try scroll.find(text: AppShellStrings.analyticsPrivacyBody(for: track))
  #expect(try body.lineLimit() == nil)
  #expect(try body.fixedSize().vertical)
  #expect(scroll.findAll(ViewType.Button.self).isEmpty)
  #expect(scroll.findAll(ViewType.Link.self).isEmpty)
  let title = try inspected.find(text: AppShellStrings.analyticsPrivacyTitle)
  #expect(!title.pathToRoot.contains("scrollView"))
  let policy = try #require(
    URL(string: track == .china ? "https://meetpr.cn/privacy/" : "https://meetpr.app/privacy"))
  #expect(try inspected.find(link: policy).url() == policy)
  let terms = try #require(
    URL(string: track == .china ? "https://meetpr.cn/terms/" : "https://meetpr.app/terms/"))
  let termsLabel = try inspected.find(link: terms).labelView().text().string()
  #expect(termsLabel == AppShellStrings.serviceTerms)
  try inspected.find(button: AppShellStrings.analyticsDecline).tap()
  #expect(declines == 1)
  #expect(confirmations == 0)
  try inspected.find(button: AppShellStrings.analyticsAgree).tap()
  #expect(confirmations == 1)
}

@Test func analyticsPrivacyBodySelectsTheRequestedBuildTrack() {
  #expect(
    AppShellStrings.analyticsPrivacyBodyKey(for: .global)
      == "appShell.privacy.analytics.body.global")
  #expect(
    AppShellStrings.analyticsPrivacyBodyKey(for: .china)
      == "appShell.privacy.analytics.body")
}

@Test func analyticsPrivacyCopyUsesAccountLifetimeInBothTracksAndLanguages() throws {
  let catalogURL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "Sources/AppShell/Resources/Localizable.xcstrings")
  let catalog = try #require(
    JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)) as? [String: Any])
  let strings = try #require(catalog["strings"] as? [String: Any])
  let accountCopy = [
    ("zh-Hans", "与你的账号关联", "匿名设备标识", "不出境"),
    ("zh-Hant", "與你的帳號關聯", "匿名裝置標識", "不出境"),
    ("en", "linked to your account", "anonymous device identifier", "transferred overseas"),
  ]
  for key in ["appShell.privacy.analytics.body", "appShell.privacy.analytics.body.global"] {
    let entry = try #require(strings[key] as? [String: Any], "Missing key: \(key)")
    let localizations = try #require(entry["localizations"] as? [String: Any])
    if key == "appShell.privacy.analytics.body" {
      for (language, account, identifier, transfer) in accountCopy {
        let localization = try #require(localizations[language] as? [String: Any])
        let unit = try #require(localization["stringUnit"] as? [String: Any])
        let text = try #require(unit["value"] as? String)
        #expect(text.contains(account))
        #expect(!text.contains(identifier))
        #expect(!text.contains(transfer))
      }
    }
    for language in ["en", "zh-Hans"] {
      let localization = try #require(localizations[language] as? [String: Any])
      let unit = try #require(localization["stringUnit"] as? [String: Any])
      let text = try #require(unit["value"] as? String)
      #expect(!text.contains("90"), "\(key) / \(language)")
      #expect(text.contains(language == "en" ? "while your account exists" : "账号存续期间"))
      #expect(text.contains(language == "en" ? "becomes anonymous records" : "无法识别你的匿名记录"))
    }
  }
}

@MainActor
@Test(arguments: [false, true], [false, true])
func analyticsPrivacyConsentFollowsTheAcceptedVersion(restoring: Bool, legacy: Bool) async throws {
  let suite = UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let versionKey = "meetpr.analytics.privacy_notice_accepted_version"
  if legacy { defaults.set(true, forKey: "meetpr.analytics.privacy_notice_confirmed") }
  let user = AuthTestSupport.user(role: .coachedStudent)
  let tokens =
    restoring
    ? InMemoryTokenStore(access: "access", refresh: "refresh", user: user)
    : InMemoryTokenStore()
  let session = Session(auth: GlobalAuthRepositorySpy(user: user), tokenStore: tokens)
  var gateOpenCount = 0
  session.privacyConsent = PrivacyConsent(defaults: defaults)
  session.analyticsIdentityChanged = { [weak session] in
    if session?.privacyConsent.accepted == true { gateOpenCount += 1 }
  }
  let live = AnalyticsRootModifier(session: session, mode: .live)
  let demo = AnalyticsRootModifier(session: session, mode: .disabled)
  #expect(!live.shouldShowSheet(splashVisible: false))
  await session.bootstrap()
  #expect(session.state == (restoring ? .authenticated(user) : .anonymous))
  #expect(!live.shouldShowSheet(splashVisible: true))
  #expect(live.shouldShowSheet(splashVisible: false) == restoring)
  #expect(!demo.shouldShowSheet(splashVisible: false))
  #expect(!session.privacyConsent.shouldPrompt(authenticated: true, demo: true))
  #expect(!session.privacyConsent.accepted)
  #expect(gateOpenCount == 0)
  if !legacy {
    defaults.set("2026-11-01", forKey: versionKey)
    #expect(live.shouldShowSheet(splashVisible: false) == restoring)
  }
  guard restoring else { return }
  defaults.set("2026-12-12", forKey: versionKey)
  #expect(live.shouldShowSheet(splashVisible: false))
  #expect(!session.privacyConsent.accepted)
  AnalyticsRootModifier.applyDecision(false, session: session)
  #expect(!session.privacyConsent.accepted)
  #expect(gateOpenCount == 0)
  #expect(!live.shouldShowSheet(splashVisible: false))
  #expect(session.state == .authenticated(user))
  AnalyticsRootModifier.applyDecision(true, session: session)
  #expect(defaults.string(forKey: versionKey) == "2026-12-14")
  #expect(gateOpenCount == 1)
  #expect(!session.privacyConsent.shouldPrompt(authenticated: true, demo: true))
  #expect(!live.shouldShowSheet(splashVisible: false))
  #expect(!demo.shouldShowSheet(splashVisible: false))
}

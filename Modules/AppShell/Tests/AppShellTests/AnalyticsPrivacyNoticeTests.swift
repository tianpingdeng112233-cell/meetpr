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

private func checkNoticeUpdate(in localizations: [String: Any], global: Bool) throws {
  let update = [
    "zh-Hans": "本次更新：伤病部位和伤病说明改为需要你单独同意后，教练才能看到；使用数据会记录得更细，例如每组的修改、"
      + "计时器、拍摄与剪辑、查看教练反馈的时长，但不含你输入的文字、聊天内容和视频画面。",
    "zh-Hant": "本次更新：傷病部位和傷病說明改為需要你單獨同意後，教練才能看到；使用資料會記錄得更細，例如每組的修改、"
      + "計時器、拍攝與剪輯、查看教練反饋的時長，但不含你輸入的文字、聊天內容和影片畫面。",
    "en":
      "What's new: your coach can see your injury areas and notes "
      + "only after you give separate consent. Usage data is now more detailed, "
      + "such as edits to each set, the rest timer, recording and trimming, "
      + "and how long you view coach feedback, but it never includes "
      + "what you type, chat content or video frames.",
  ]
  for (language, paragraph) in update {
    let locale = try #require(localizations[language] as? [String: Any])
    let unit = try #require(locale["stringUnit"] as? [String: Any])
    let text = try #require(unit["value"] as? String)
    if global {
      #expect(!text.contains(paragraph))
    } else {
      let paragraphs = text.components(separatedBy: "\n\n")
      #expect(paragraphs.count == 2)
      #expect(paragraphs.first == paragraph)
    }
  }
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
    try checkNoticeUpdate(in: localizations, global: key.hasSuffix(".global"))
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
  session.privacyConsent = PrivacyConsent(suiteName: suite)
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
  #expect(defaults.string(forKey: versionKey) == AnalyticsRootModifier.currentNoticeVersion)
  #expect(gateOpenCount == 1)
  #expect(!session.privacyConsent.shouldPrompt(authenticated: true, demo: true))
  #expect(!live.shouldShowSheet(splashVisible: false))
  #expect(!demo.shouldShowSheet(splashVisible: false))
}

@MainActor
@Test(arguments: [true, false])
func restoredNoticeDecisionSurvivesRedrawAndRelaunchUntilNextRevision(agree: Bool) async throws {
  let suite = UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let key = "meetpr.analytics.privacy_notice_accepted_version"
  let user = AuthTestSupport.user(role: .coachedStudent)
  func restore(_ consent: PrivacyConsent) async -> Session {
    let tokens = InMemoryTokenStore(access: "access", refresh: "refresh", user: user)
    let session = Session(auth: GlobalAuthRepositorySpy(user: user), tokenStore: tokens)
    session.privacyConsent = consent
    await session.bootstrap()
    return session
  }
  func visible(_ session: Session) -> Bool {
    AnalyticsRootModifier(session: session, mode: .live).shouldShowSheet(splashVisible: false)
  }

  defaults.set("2026-12-12", forKey: key)
  let first = await restore(PrivacyConsent(suiteName: suite))
  #expect(visible(first))
  #expect(!first.privacyConsent.accepted)
  AnalyticsRootModifier.applyDecision(agree, session: first)
  for _ in 0..<3 { #expect(!visible(first)) }
  let relaunched = await restore(PrivacyConsent(suiteName: suite))
  #expect(!visible(relaunched))
  #expect(relaunched.privacyConsent.accepted == agree)
  let current = AnalyticsRootModifier.currentNoticeVersion
  #expect(defaults.string(forKey: key) == (agree ? current : "declined:" + current))

  // Isolated test identifier only. No assumption about the v2.4 effective date.
  let next = UUID().uuidString
  defaults.set(agree ? "2026-12-14" : "declined:2026-12-14", forKey: key)
  let upgraded = await restore(PrivacyConsent(suiteName: suite, version: next))
  let canSend = upgraded.privacyConsent.stillConsented
  #expect(visible(upgraded))
  #expect(!canSend())
  #expect(!upgraded.privacyConsent.accepted)
  AnalyticsRootModifier.applyDecision(true, session: upgraded)
  #expect(defaults.string(forKey: key) == next)
  #expect(upgraded.privacyConsent.accepted)
  #expect(canSend())
  #expect(!visible(upgraded))
  let reopened = await restore(PrivacyConsent(suiteName: suite, version: next))
  #expect(!visible(reopened))
  #expect(reopened.privacyConsent.accepted)
  AnalyticsRootModifier.applyDecision(false, session: reopened)
  #expect(!canSend())
  #expect(!visible(reopened))
}

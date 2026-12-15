import Foundation
import Testing

@testable import AppShell

@Test func analyticsLoginRestoresOnlySameOwnerInSameEnvironment() throws {
  let suite = UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let account = UUID()
  let prod = try #require(URL(string: "https://one.example.com"))
  let other = try #require(URL(string: "https://two.example.com"))
  func owner(_ user: UUID?, _ resume: Bool, _ url: URL) -> UUID {
    AnalyticsLogin.owner(
      user: user, environment: url, policy: AnalyticsRootModifier.currentNoticeVersion,
      resume: resume, defaults: defaults)
  }
  let first = owner(account, false, prod)
  #expect(owner(account, true, prod) == first)
  #expect(owner(account, true, other) != first)
  #expect(owner(nil, true, prod) != first)
  #expect(owner(UUID(), true, prod) != first)
  #expect(owner(account, false, prod) != first)
  let anonymous = owner(nil, true, prod)
  #expect(owner(nil, true, prod) == anonymous)
  #expect(owner(nil, false, prod) != anonymous)
  let old = AnalyticsLogin.owner(
    user: account, environment: prod, policy: "2026-12-12", resume: true, defaults: defaults)
  #expect(owner(account, true, prod) != old)
}

@Test func analyticsPolicyRequiresCurrentVersionAndLiveMode() {
  #expect(!PrivacyConsent.accepts(nil, live: true))
  #expect(!PrivacyConsent.accepts("126.1", live: true))
  #expect(!PrivacyConsent.accepts("2.1", live: true))
  #expect(!PrivacyConsent.accepts("2026-12-12", live: true))
  #expect(!PrivacyConsent.accepts(AnalyticsRootModifier.currentNoticeVersion, live: false))
  #expect(PrivacyConsent.accepts(AnalyticsRootModifier.currentNoticeVersion, live: true))
  #expect(
    !PrivacyConsent.accepts("declined:" + AnalyticsRootModifier.currentNoticeVersion, live: true))
  #expect(!PrivacyConsent.needsDecision("declined:" + AnalyticsRootModifier.currentNoticeVersion))
  #expect(PrivacyConsent.needsDecision("declined:2026-12-12"))
  #expect(PrivacyConsent.needsDecision("2026-12-12"))
}

@Test func consentedColdOpenWaitsForRestorationAndIsClaimedOnce() {
  let opening = AnalyticsColdOpen(consented: true)
  #expect(!opening.claim(ready: false, restoredLogin: true))
  #expect(opening.claim(ready: true, restoredLogin: true))
  #expect(!opening.claim(ready: true, restoredLogin: true))
  #expect(!AnalyticsColdOpen(consented: false).claim(ready: true, restoredLogin: true))
}

@Test func coldOpenCannotFollowTheNextInteractiveLogin() {
  let opening = AnalyticsColdOpen(consented: true)
  #expect(!opening.claim(ready: true, restoredLogin: false))
  #expect(!opening.claim(ready: true, restoredLogin: true))
}

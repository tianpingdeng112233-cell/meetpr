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
      user: user, environment: url, policy: "2.3", resume: resume, defaults: defaults)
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
    user: account, environment: prod, policy: "2.2", resume: true, defaults: defaults)
  #expect(owner(account, true, prod) != old)
}

@Test func analyticsPolicyRequiresCurrentVersionAndLiveMode() {
  #expect(!AnalyticsRootModifier.accepts(nil, live: true))
  #expect(!AnalyticsRootModifier.accepts("126.1", live: true))
  #expect(!AnalyticsRootModifier.accepts("2.1", live: true))
  #expect(!AnalyticsRootModifier.accepts("2.2", live: true))
  #expect(!AnalyticsRootModifier.accepts("2.3", live: false))
  #expect(AnalyticsRootModifier.accepts("2.3", live: true))
  #expect(!AnalyticsRootModifier.accepts("declined:2.3", live: true))
  #expect(!AnalyticsRootModifier.needsDecision("declined:2.3"))
  #expect(AnalyticsRootModifier.needsDecision("declined:2.2"))
  #expect(AnalyticsRootModifier.needsDecision("2.2"))
}

@Test func consentedColdOpenWaitsForRestorationAndIsClaimedOnce() {
  let opening = AnalyticsColdOpen(consented: true)
  #expect(!opening.claim(ready: false))
  #expect(opening.claim(ready: true))
  #expect(!opening.claim(ready: true))
  #expect(!AnalyticsColdOpen(consented: false).claim(ready: true))
}

import Testing

@testable import Networking

@Test func chinaLegalLinksOpenInAppMode() {
  #expect(LegalLinks.privacy(for: .china).absoluteString == "https://meetpr.cn/privacy/?from=app")
  #expect(LegalLinks.terms(for: .china).absoluteString == "https://meetpr.cn/terms/?from=app")
  let injuryConsent = LegalLinks.injuryConsent(for: .china)
  #expect(injuryConsent.absoluteString == "https://meetpr.cn/privacy/?from=app#injury-consent")
  #expect(injuryConsent.fragment == "injury-consent")
}

@Test func globalLegalLinksOpenTheEnglishPolicyAndTerms() {
  #expect(LegalLinks.privacy(for: .global).absoluteString == "https://meetpr.app/privacy/en")
  #expect(LegalLinks.terms(for: .global).absoluteString == "https://meetpr.app/terms/")
  #expect(LegalLinks.injuryConsent(for: .global) == LegalLinks.privacy(for: .global))
}

@Test func suspensionSupportUsesAppModeOnlyInChina() {
  #expect(LegalLinks.support(for: .china).absoluteString == "https://meetpr.cn/support/?from=app")
  #expect(LegalLinks.support(for: .global).absoluteString == "https://meetpr.cn/support/")
}

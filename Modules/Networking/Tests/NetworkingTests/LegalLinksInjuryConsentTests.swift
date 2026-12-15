import Testing

@testable import Networking

@Test func injuryConsentLinkOpensThePolicySection() {
  #expect(
    LegalLinks.injuryConsent(for: .china).absoluteString
      == "https://meetpr.cn/privacy/#injury-consent")
  #expect(LegalLinks.injuryConsent(for: .global) == LegalLinks.privacy(for: .global))
}

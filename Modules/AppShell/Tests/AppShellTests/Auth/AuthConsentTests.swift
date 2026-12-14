import Foundation
import Testing

@testable import AppShell

private let versionKey = "meetpr.analytics.privacy_notice_accepted_version"
private let legacyKey = "meetpr.analytics.privacy_notice_confirmed"

@Test(arguments: [false, true], [false, true])
func anonymousSessionNeverShowsPrivacyNotice(accepted: Bool, demo: Bool) {
  #expect(!shouldShowPrivacyNotice(authenticated: false, accepted: accepted, demo: demo))
}

@Test func restoredStudentNeedsNoticeOnlyUntilAcceptance() {
  #expect(shouldShowPrivacyNotice(authenticated: true, accepted: false, demo: false))
  #expect(!shouldShowPrivacyNotice(authenticated: true, accepted: true, demo: false))
}

@Test(arguments: [false, true])
func demoNeverShowsPrivacyNotice(accepted: Bool) {
  #expect(!shouldShowPrivacyNotice(authenticated: true, accepted: accepted, demo: true))
}

@MainActor
@Test(arguments: [false, true])
func emailSubmissionRequiresConsentAndOnlyRecordsItAfterSuccess(registering: Bool) async throws {
  let domain = "AuthConsentTests.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: domain))
  defer { defaults.removePersistentDomain(forName: domain) }
  var gateOpenCount = 0
  let repository = InMemoryAuthRepository()
  let session = Session(auth: repository, tokenStore: InMemoryTokenStore())
  session.privacyConsent = PrivacyConsent(defaults: defaults) { gateOpenCount += 1 }
  let login = GlobalLoginViewModel()
  let register = GlobalRegisterViewModel()
  login.email = "student@example.com"
  login.password = "password123"
  register.email = login.email
  register.password = login.password
  func submit() async {
    if registering {
      await register.submit(using: session)
    } else {
      await login.signInWithEmail(using: session)
    }
  }
  await submit()
  #expect(session.state == .anonymous)
  #expect(!session.privacyConsent.accepted)
  #expect(gateOpenCount == 0)
  #expect(
    (registering ? register.toastMessage : login.toastMessage)
      == "Please read and agree to the Terms of Service and Privacy Policy first.")
  if registering { register.hasAgreed = true } else { login.hasAgreed = true }
  #expect((registering ? register.toastMessage : login.toastMessage) == nil)
  await repository.setForcedError(.network)
  await submit()
  #expect(!session.privacyConsent.accepted)
  #expect(defaults.object(forKey: versionKey) == nil)
  #expect(gateOpenCount == 0)
  await repository.setForcedError(nil)
  await submit()
  #expect(session.privacyConsent.accepted)
  #expect(defaults.string(forKey: versionKey) == "2026-12-12")
  #expect(defaults.object(forKey: legacyKey) == nil)
  #expect(gateOpenCount == 1)
  await session.logout()
  #expect(session.privacyConsent.accepted)
}

@MainActor
@Test(arguments: [InteractiveLoginChannel.apple, .google])
func socialLoginRecordsVersionBeforeOpeningGate(channel: InteractiveLoginChannel) async throws {
  let domain = "AuthConsentTests.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: domain))
  defer { defaults.removePersistentDomain(forName: domain) }
  let user = AuthTestSupport.user(role: .coachedStudent)
  let session = Session(auth: GlobalAuthRepositorySpy(user: user), tokenStore: InMemoryTokenStore())
  var versionAtGate: String?
  session.privacyConsent = PrivacyConsent(defaults: defaults) {
    versionAtGate = defaults.string(forKey: versionKey)
  }
  try await channel.signIn(using: session)
  #expect(session.state == .authenticated(user))
  #expect(versionAtGate == "2026-12-12")
  #expect(defaults.object(forKey: legacyKey) == nil)
}

@MainActor
@Test func uncheckedSocialLoginStopsBeforeAuthorizationOrNonceRequest() async {
  let repository = GlobalAuthRepositorySpy(user: AuthTestSupport.user(role: .coachedStudent))
  let session = Session(auth: repository, tokenStore: InMemoryTokenStore())
  let login = GlobalLoginViewModel(googleOAuth: UnexpectedGoogleAuthorization())
  await login.prepareApple(using: session)
  #expect(await repository.challengeRequests == 0)
  #expect(login.appleNonceHash == nil)
  #expect(
    login.toastMessage == "Please read and agree to the Terms of Service and Privacy Policy first.")
  login.toastMessage = nil
  await login.signInWithGoogle(using: session)
  #expect(
    login.toastMessage == "Please read and agree to the Terms of Service and Privacy Policy first.")
  #expect(session.state == .anonymous)
}

private struct UnexpectedGoogleAuthorization: GoogleOAuthAuthorizing {
  func authorize() async throws -> String {
    Issue.record("Unchecked Google button started authorization")
    return ""
  }
}

@MainActor
@Test func uncheckedEmailFormsNeverReachRepository() async {
  let repository = GlobalAuthRepositorySpy(user: AuthTestSupport.user(role: .coachedStudent))
  let session = Session(auth: repository, tokenStore: InMemoryTokenStore())
  let login = GlobalLoginViewModel()
  login.email = "student@example.com"
  login.password = "password123"
  let register = GlobalRegisterViewModel()
  register.email = login.email
  register.password = login.password
  #expect(login.canSubmitEmail && register.canSubmit)
  await login.signInWithEmail(using: session)
  await register.submit(using: session)
  #expect(await repository.emailAttempts == 0)
}

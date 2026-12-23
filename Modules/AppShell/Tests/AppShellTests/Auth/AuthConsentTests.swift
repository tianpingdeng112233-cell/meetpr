import Foundation
import Networking
import Testing

@testable import Analytics
@testable import AppShell

private let versionKey = "meetpr.analytics.privacy_notice_accepted_version"
private let legacyKey = "meetpr.analytics.privacy_notice_confirmed"

@Test(arguments: [false, true], [false, true])
func anonymousSessionNeverShowsPrivacyNotice(accepted: Bool, demo: Bool) {
  #expect(
    !shouldShowPrivacyNotice(
      authenticated: false, decision: accepted ? AnalyticsRootModifier.currentNoticeVersion : nil,
      demo: demo))
}

@Test func restoredStudentNeedsNoticeOnlyUntilAcceptance() {
  #expect(shouldShowPrivacyNotice(authenticated: true, decision: nil, demo: false))
  #expect(
    !shouldShowPrivacyNotice(
      authenticated: true, decision: AnalyticsRootModifier.currentNoticeVersion, demo: false))
}

@Test(arguments: [false, true])
func demoNeverShowsPrivacyNotice(accepted: Bool) {
  #expect(
    !shouldShowPrivacyNotice(
      authenticated: true, decision: accepted ? AnalyticsRootModifier.currentNoticeVersion : nil,
      demo: true))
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
  session.privacyConsent = PrivacyConsent(suiteName: domain)
  session.analyticsIdentityChanged = { [weak session] in
    guard let session, case .authenticated = session.state else { return }
    #expect(session.privacyConsent.accepted)
    #expect(!session.restoredLogin)
    gateOpenCount += 1
  }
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
  #expect(defaults.string(forKey: versionKey) == AnalyticsRootModifier.currentNoticeVersion)
  #expect(defaults.object(forKey: legacyKey) == nil)
  #expect(gateOpenCount == 1)
  await session.logout()
  #expect(session.privacyConsent.accepted)
}

@MainActor
@Test func withdrawingPrivacyConsentLogsOutAndRequiresFreshConsentAfterInterruption() async throws {
  let domain = "AuthConsentTests.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: domain))
  defer { defaults.removePersistentDomain(forName: domain) }
  let consent = PrivacyConsent(suiteName: domain)
  consent.confirm()
  defaults.set(true, forKey: legacyKey)
  let user = AuthTestSupport.user(role: .coachedStudent)
  let auth = GlobalAuthRepositorySpy(user: user)
  let tokens = InMemoryTokenStore(access: "access", refresh: "refresh", user: user)
  let session = Session(auth: auth, tokenStore: tokens) {
    // Logout cleanup runs before credentials are erased. Simulate relaunch at this point.
    #expect(await tokens.accessToken() != nil)
    #expect(!consent.accepted)
    let restored = await Session(auth: auth, tokenStore: tokens)
    await MainActor.run { restored.privacyConsent = PrivacyConsent(suiteName: domain) }
    await restored.bootstrap()
    await MainActor.run {
      #expect(restored.state == .authenticated(user))
      let notice = AnalyticsRootModifier(session: restored, mode: .live)
      #expect(notice.shouldShowSheet(splashVisible: false))
    }
  }
  session.privacyConsent = consent
  await session.bootstrap()
  let root = AnalyticsRootModifier(session: session, mode: .live)
  #expect(!root.shouldShowSheet(splashVisible: false))
  var changes: [Session.State] = []
  session.analyticsIdentityChanged = { [weak session] in
    guard let session else { return }
    changes.append(session.state)
    let notice = AnalyticsRootModifier(session: session, mode: .live)
    #expect(!notice.shouldShowSheet(splashVisible: false))
  }
  let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
  await session.withdrawPrivacyConsent(analytics: Analytics(directory: folder))
  #expect(changes == [.authenticating, .anonymous])
  #expect(session.state == .anonymous)
  #expect(defaults.object(forKey: versionKey) == nil)
  #expect(defaults.object(forKey: legacyKey) == nil)
  #expect(await tokens.accessToken() == nil)
  #expect(await tokens.refreshToken() == nil)
  #expect(await tokens.cachedUser() == nil)
}

private func isolatedAnalytics(folder: URL, domain: String) throws -> Analytics {
  let store = AnalyticsSessionStore(defaults: try #require(UserDefaults(suiteName: domain)))
  return Analytics(directory: folder) {
    AnalyticsCore(
      queue: EventQueueStore(directory: folder), session: store,
      installCrashCapture: { _, _ in nil }, updateCrashCapture: { _ in })
  }
}

@MainActor
@Test(arguments: [false, true])
func withdrawingPrivacyConsentDropsUsageUntilCheckedLogin(logoutFirst: Bool) async throws {
  let domain = "AuthConsentTests.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: domain))
  let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
  let analytics = try isolatedAnalytics(folder: folder, domain: domain)
  defer {
    analytics.stopCollection()
    defaults.removePersistentDomain(forName: domain)
    try? FileManager.default.removeItem(at: folder)
  }
  let user = AuthTestSupport.user(role: .coachedStudent)
  let tokens = InMemoryTokenStore(access: "access", refresh: "refresh", user: user)
  let session = Session(auth: GlobalAuthRepositorySpy(user: user), tokenStore: tokens)
  session.privacyConsent = PrivacyConsent(suiteName: domain)
  session.privacyConsent.confirm()
  AnalyticsRootModifier.observeIdentity(session: session, analytics: analytics) { _, _ in
    throw URLError(.notConnectedToInternet)
  }
  await session.bootstrap()
  let original = try #require(analytics.deliveryRecorder(for: user.id)?.0)
  let signal = await analytics.prepareFrictionFeedback(
    flow: .recordSet, fromScreen: .todayWorkout, trigger: .reEdit)
  try #require(signal != nil)
  try #require(await EventQueueStore(directory: folder).count() > 0)
  if logoutFirst {
    // A session expiry may finish before the confirmed button's task runs.
    await session.logout()
    #expect(session.privacyConsent.accepted)
  }
  await session.withdrawPrivacyConsent(analytics: analytics)
  #expect(!session.privacyConsent.accepted)
  #expect(!analytics.canCollect)
  #expect(await EventQueueStore(directory: folder).count() == 0)
  let login = GlobalLoginViewModel(buildTrack: .china)
  login.email = "student@example.com"
  login.password = UUID().uuidString
  await login.signInWithEmail(using: session)
  #expect(session.state == .anonymous)
  #expect(!analytics.canCollect)
  login.hasAgreed = true
  await login.signInWithEmail(using: session)
  #expect(session.privacyConsent.accepted)
  #expect(session.state == .authenticated(user))
  let next = try #require(analytics.deliveryRecorder(for: user.id)?.0)
  #expect(next != original)
  let fresh = await analytics.prepareFrictionFeedback(
    flow: .recordSet, fromScreen: .todayWorkout, trigger: .reEdit)
  #expect(fresh != nil)
  #expect(await EventQueueStore(directory: folder).count() == 1)
}

@MainActor
@Test func interruptedWithdrawalNeverResumesTheOldQueueWhenConsentIsGrantedAgain() async throws {
  let domain = "AuthConsentTests.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: domain))
  let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
  let analytics = try isolatedAnalytics(folder: folder, domain: domain)
  defer {
    analytics.stopCollection()
    defaults.removePersistentDomain(forName: domain)
    try? FileManager.default.removeItem(at: folder)
  }
  // The process died after removing consent but before deleting the offline queue.
  let user = AuthTestSupport.user(role: .coachedStudent)
  let previous = AnalyticsLogin.owner(
    user: user.id, environment: BuildConfig.backendBaseURL,
    policy: AnalyticsRootModifier.currentNoticeVersion, resume: false, defaults: defaults)
  await EventQueueStore(directory: folder).enqueue(
    AnalyticsEnvelope(
      eventID: UUID(), sessionID: UUID(), seq: 0, name: .appOpen, props: [:],
      schemaVersion: 1, timestamp: .now))
  try #require(await EventQueueStore(directory: folder).count() == 1)
  let session = Session(
    auth: GlobalAuthRepositorySpy(user: user),
    tokenStore: InMemoryTokenStore(access: "access", refresh: "refresh", user: user))
  session.privacyConsent = PrivacyConsent(suiteName: domain)
  AnalyticsRootModifier.observeIdentity(session: session, analytics: analytics) { _, _ in
    throw URLError(.notConnectedToInternet)
  }
  await session.bootstrap()
  #expect(!analytics.canCollect)
  AnalyticsRootModifier.applyDecision(true, session: session)
  let owner = try #require(analytics.deliveryRecorder(for: user.id)?.0)
  #expect(owner != previous)
  #expect(await EventQueueStore(directory: folder).count() == 0)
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
  session.privacyConsent = PrivacyConsent(suiteName: domain)
  session.analyticsIdentityChanged = { [weak session] in
    guard let session, case .authenticated = session.state else { return }
    versionAtGate = defaults.string(forKey: versionKey)
  }
  try await channel.signIn(using: session)
  #expect(session.state == .authenticated(user))
  #expect(versionAtGate == AnalyticsRootModifier.currentNoticeVersion)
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

// swiftlint:disable sorted_imports
import CoreModels
import CryptoKit
import Foundation
import Networking
import OSLog
import Observation
import StudentKit

// swiftlint:enable sorted_imports

@Observable
@MainActor
@available(iOS 17.0, macOS 14.0, *)
public final class Session {
  public enum State: Equatable, Sendable {
    case anonymous
    case authenticating
    case authenticated(User)
  }

  enum LoginBlockReason {
    case studentAccountRequired
  }

  private(set) var loginBlockReason: LoginBlockReason?
  func clearLoginBlockReason() { loginBlockReason = nil }

  @ObservationIgnored
  static let logger = Logger(subsystem: "com.meetpr.app.appshell", category: "auth")

  @ObservationIgnored var onStudentLogin: @MainActor () -> Void = PhoneAccount.loginSucceeded
  var phoneFeature = StudentPhoneFeature()
  var emailRegistrationGeneration: UInt?
  var accountRevision = 0

  public var showsSuspensionNotice = false
  public internal(set) var state: State = .anonymous {
    didSet { if state.changesIdentity(from: oldValue) { analyticsIdentityChanged?() } }
  }
  @ObservationIgnored var analyticsIdentityChanged: (() -> Void)?
  @ObservationIgnored private(set) var restoredLogin = true
  /// True once the cold-start session restore has settled, whatever it settled on.
  public private(set) var hasBootstrapped = false

  @ObservationIgnored var privacyConsent = PrivacyConsent()
  @ObservationIgnored let auth: any AuthRepository
  @ObservationIgnored let tokenStore: any TokenStoring
  @ObservationIgnored let timezoneStore: any TimezoneStoring
  @ObservationIgnored let currentTimezoneIdentifier: @Sendable () -> String
  @ObservationIgnored let reportsTimezoneOnBootstrap: Bool
  @ObservationIgnored private let onLogout: (@Sendable () async -> Void)?
  @ObservationIgnored private var errorTask: Task<Void, Never>?
  @ObservationIgnored private var bootstrapTask: Task<Void, Never>?
  // Preserve ownership of requests prepared before a rotation without retaining
  // old bearer credentials. Discard them after logout cleanup or before login.
  @ObservationIgnored private var issuedTokens: Set<SHA256.Digest> = []
  @ObservationIgnored private var refreshTask: Task<String, Error>?
  @ObservationIgnored var timezoneReportsInFlight: Set<TimezoneReport> = []
  /// Every login/bootstrap/logout gets a new generation. Completion handlers
  /// must match it before they are allowed to write credentials or UI state.
  @ObservationIgnored private(set) var sessionGeneration: UInt = 0

  struct TimezoneReport: Hashable {
    let userID: UUID
    let identifier: String
  }

  public init(
    auth: any AuthRepository,
    tokenStore: any TokenStoring,
    timezoneStore: any TimezoneStoring,
    currentTimezoneIdentifier: @escaping @Sendable () -> String,
    reportsTimezoneOnBootstrap: Bool,
    onLogout: (@Sendable () async -> Void)? = nil
  ) {
    self.auth = auth
    self.tokenStore = tokenStore
    self.timezoneStore = timezoneStore
    self.currentTimezoneIdentifier = currentTimezoneIdentifier
    self.reportsTimezoneOnBootstrap = reportsTimezoneOnBootstrap
    self.onLogout = onLogout
  }

  public convenience init(
    auth: any AuthRepository,
    tokenStore: any TokenStoring,
    onLogout: (@Sendable () async -> Void)? = nil
  ) {
    self.init(
      auth: auth,
      tokenStore: tokenStore,
      timezoneStore: UserDefaultsTimezoneStore(),
      currentTimezoneIdentifier: { TimeZone.current.identifier },
      reportsTimezoneOnBootstrap: BuildConfig.buildTrack == .global,
      onLogout: onLogout
    )
  }

  private func performBootstrap() async {
    // The root `.task` calls bootstrap() unconditionally. Once an interactive
    // login/signup has settled the session, never re-run the silent-refresh
    // flow: driving an authenticated session back through `.authenticating`
    // tears down the signed-in subtree and cancels the student tabs' in-flight
    // first-load `.task`s, which then surface as a spurious "cancelled" error
    // on high-latency networks. Bootstrap only ever runs from a cold start.
    guard case .anonymous = state else { return }
    let generation = beginSessionTransition()
    state = .authenticating
    let refreshToken = await tokenStore.refreshToken()
    guard isCurrentSession(generation) else { return }
    let cachedUser = await tokenStore.cachedUser()
    guard isCurrentSession(generation) else { return }
    if let cachedUser, !BuildConfig.allowsAppLogin(for: cachedUser.role) {
      await blockLogin(generation: generation)
      return
    }
    guard let refreshToken, let cachedUser else {
      await tokenStore.clear()
      guard isCurrentSession(generation) else { return }
      state = .anonymous
      return
    }

    await settleBootstrapRefresh(
      refreshToken: refreshToken, cachedUser: cachedUser, generation: generation)
  }

  func analyticsAccessToken(generation: UInt, userID: UUID?) async -> String? {
    guard let userID, isCurrentSession(generation), case .authenticated(let user) = state,
      user.id == userID, let token = await tokenStore.accessToken(),
      isCurrentSession(generation), case .authenticated(let current) = state,
      current.id == userID
    else { return nil }
    return token
  }

  private func settleBootstrapRefresh(
    refreshToken: String, cachedUser: User, generation: UInt
  ) async {
    do {
      let tokens = try await auth.refresh(refreshToken: refreshToken)
      guard isCurrentSession(generation) else { return }
      await tokenStore.save(access: tokens.accessToken, refresh: tokens.refreshToken)
      guard isCurrentSession(generation) else { return }
      await tokenStore.saveUser(cachedUser)
      guard isCurrentSession(generation) else { return }
      rememberAccessToken(tokens.accessToken)
      state = .authenticated(cachedUser)
      if reportsTimezoneOnBootstrap {
        await reportTimezoneIfNeeded(
          userID: cachedUser.id,
          accessToken: tokens.accessToken,
          generation: generation
        )
      }
    } catch {
      guard isCurrentSession(generation) else { return }
      Self.logger.warning("bootstrap_refresh_failed \(String(describing: error))")
      // Transient failures keep the cached session so a flaky launch does not force login.
      // Every other refresh failure is fail-closed: clear stale credentials and return to auth.
      if Self.shouldKeepCachedSession(afterBootstrapRefreshError: error) {
        state = .authenticated(cachedUser)
      } else {
        await tokenStore.clear()
        guard isCurrentSession(generation) else { return }
        state = .anonymous
        noteSuspension(error)
      }
    }
  }

  public func logout() async {
    restoredLogin = false
    let generation = beginSessionTransition(keepingCleanupTokens: true)
    // Remove the authenticated role subtree before session cleanup mutates its
    // dependencies. The logout hook still has access to the current token, so
    // chat can finish orphan-attachment cleanup before credentials disappear.
    state = .authenticating
    await onLogout?()
    guard isCurrentSession(generation) else { return }
    issuedTokens.removeAll()
    await tokenStore.clear()
    guard isCurrentSession(generation) else { return }
    state = .anonymous
  }

}

extension Session {
  private var canAuthorizeRequest: Bool {
    if case .authenticated = state { return true }
    return state == .authenticating && RequestAuthorization.isChatAttachmentCleanup
  }

  public func bind(to api: APIClient) {
    api.bindAuthorization { [weak self] token in
      let fingerprint = SHA256.hash(data: Data(token.utf8))
      guard let self, self.canAuthorizeRequest, self.issuedTokens.contains(fingerprint) else {
        throw CancellationError()
      }
      let generation = self.sessionGeneration
      return RequestAuthorization(
        isCurrent: { [weak self] in
          guard let self else { return false }
          return self.isCurrentSession(generation) && self.issuedTokens.contains(fingerprint)
        },
        recover: { [weak self] in
          guard let self, self.isCurrentSession(generation) else { throw CancellationError() }
          return try await self.recoverAccessToken(rejectedAccessToken: token)
        })
    }
    errorTask?.cancel()
    errorTask = Task { [weak self, stream = api.errorStream] in
      for await failure in stream {
        guard let self else { return }
        guard let authorization = failure.authorization, authorization.isCurrent(),
          case .authenticated = self.state, await self.tokenStore.accessToken() == failure.token,
          authorization.isCurrent()
        else { continue }
        switch failure.error {
        case .accountSuspended: await self.logoutForSuspension()
        case .authInvalid: await self.logout()
        default: continue
        }
      }
    }
  }

  func rememberAccessToken(_ token: String) {
    issuedTokens.insert(SHA256.hash(data: Data(token.utf8)))
  }

  func recoverAccessToken(rejectedAccessToken: String) async throws -> String {
    let generation = sessionGeneration
    guard case .authenticated = state else {
      throw SessionStateReaderError.missingAccessToken
    }
    guard let currentAccessToken = await tokenStore.accessToken() else {
      guard isCurrentSession(generation) else {
        throw SessionStateReaderError.missingAccessToken
      }
      await logout()
      throw SessionStateReaderError.missingAccessToken
    }
    guard isCurrentSession(generation) else {
      throw SessionStateReaderError.missingAccessToken
    }

    // A concurrent request may already have rotated the token after this
    // request was sent. Reuse that token instead of rotating refresh tokens again.
    if currentAccessToken != rejectedAccessToken {
      guard issuedTokens.contains(SHA256.hash(data: Data(rejectedAccessToken.utf8))) else {
        throw CancellationError()
      }
      return currentAccessToken
    }
    return try await refreshForRequest()
  }

  func refreshAccessToken() async throws -> String {
    let generation = sessionGeneration
    let task: Task<String, Error>
    if let refreshTask {
      task = refreshTask
    } else {
      // Register before the first suspension. The owner also commits and
      // clears the flight, so a late waiter cannot clear a newer refresh.
      task = Task { try await self.performRefresh(generation: generation) }
      refreshTask = task
    }
    let access = try await task.value
    guard isCurrentSession(generation) else { throw CancellationError() }
    return access
  }

  private func performRefresh(generation: UInt) async throws -> String {
    defer { if isCurrentSession(generation) { refreshTask = nil } }
    guard isCurrentSession(generation) else { throw CancellationError() }
    guard let refreshToken = await tokenStore.refreshToken() else {
      throw SessionStateReaderError.missingAccessToken
    }
    guard isCurrentSession(generation) else { throw CancellationError() }
    do {
      let tokens = try await auth.refresh(refreshToken: refreshToken)
      guard isCurrentSession(generation) else { throw CancellationError() }
      await tokenStore.save(access: tokens.accessToken, refresh: tokens.refreshToken)
      guard isCurrentSession(generation) else { throw CancellationError() }
      rememberAccessToken(tokens.accessToken)
      return tokens.accessToken
    } catch {
      guard isCurrentSession(generation) else { throw CancellationError() }
      if (error as? AuthRepositoryError)?.isSuspension == true {
        await logoutForSuspension()
        throw SessionStateReaderError.authenticationExpired
      }
      if Self.shouldClearSession(afterRefreshError: error) {
        await logout()
        throw SessionStateReaderError.authenticationExpired
      }
      throw error
    }
  }

  private func logoutForSuspension() async {
    await logout()
    if state == .anonymous { showsSuspensionNotice = true }
  }

  func noteSuspension(_ error: any Error) {
    if (error as? AuthRepositoryError)?.isSuspension == true { showsSuspensionNotice = true }
  }

  func beginSessionTransition(keepingCleanupTokens: Bool = false) -> UInt {
    clearLoginBlockReason()
    sessionGeneration &+= 1
    if !keepingCleanupTokens { issuedTokens.removeAll() }
    refreshTask?.cancel()
    refreshTask = nil
    return sessionGeneration
  }

  func isCurrentSession(_ generation: UInt) -> Bool {
    generation == sessionGeneration
  }

  func currentSessionGeneration() -> UInt {
    sessionGeneration
  }

  private static func shouldClearSession(afterRefreshError error: Error) -> Bool {
    guard let authError = error as? AuthRepositoryError else {
      return false
    }
    return authError.clearsBootstrapSession
  }

  private static func shouldKeepCachedSession(afterBootstrapRefreshError error: Error) -> Bool {
    guard let authError = error as? AuthRepositoryError else {
      return false
    }
    switch authError {
    case .decoding, .network, .server:
      return true
    case .backend(429, _, _):
      // 429 is throttling, not a credential verdict: keep the cached session.
      return true
    case .backend:
      return false
    }
  }
}

@available(iOS 17.0, macOS 14.0, *)
extension Session: @unchecked Sendable {}

extension Session {
  @discardableResult
  func establishSession(
    _ result: AuthResult, generation: UInt, confirmsPrivacy: Bool = false
  ) async throws -> AuthResult? {
    guard isCurrentSession(generation) else { throw CancellationError() }
    guard BuildConfig.allowsAppLogin(for: result.user.role) else {
      await blockLogin(generation: generation)
      return nil
    }
    await tokenStore.save(access: result.accessToken, refresh: result.refreshToken)
    guard isCurrentSession(generation) else { throw CancellationError() }
    await tokenStore.saveUser(result.user)
    guard isCurrentSession(generation) else { throw CancellationError() }
    rememberAccessToken(result.accessToken)
    restoredLogin = false
    if BuildConfig.buildTrack == .china { onStudentLogin() }
    if confirmsPrivacy { privacyConsent.confirm() }
    state = .authenticated(result.user)
    return result
  }

  private func blockLogin(generation: UInt) async {
    guard isCurrentSession(generation) else { return }
    await tokenStore.clear()
    guard isCurrentSession(generation) else { return }
    loginBlockReason = .studentAccountRequired
    state = .anonymous
  }

  public func bootstrap() async {
    defer { hasBootstrapped = true }
    if let bootstrapTask {
      await bootstrapTask.value
      return
    }
    guard loginBlockReason == nil, case .anonymous = state else { return }
    let task = Task { await self.performBootstrap() }
    bootstrapTask = task
    await task.value
    bootstrapTask = nil
  }
}

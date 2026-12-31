import Foundation

@MainActor
@available(iOS 17.0, macOS 14.0, *)
extension Session {
  public func fetchAuthChallenge() async throws -> AuthChallenge {
    try await auth.fetchChallenge()
  }

  public func signInWithApple(
    identityToken: String,
    nonce: String,
    authorizationCode: String?
  ) async throws {
    let timezone = currentTimezoneIdentifier()
    let result = try await authenticate {
      try await auth.signInWithApple(
        identityToken: identityToken,
        nonce: nonce,
        authorizationCode: authorizationCode,
        timezone: timezone
      )
    }
    await reportTimezoneAfterLoginIfNeeded(result: result, timezone: timezone)
  }

  public func signInWithGoogle(idToken: String) async throws {
    let timezone = currentTimezoneIdentifier()
    let result = try await authenticate {
      try await auth.signInWithGoogle(idToken: idToken, timezone: timezone)
    }
    await reportTimezoneAfterLoginIfNeeded(result: result, timezone: timezone)
  }

  public func registerWithEmail(email: String, password: String, code: String? = nil) async throws {
    let timezone = currentTimezoneIdentifier()
    let result = try await authenticate {
      if code != nil { emailRegistrationGeneration = currentSessionGeneration() }
      if let code {
        return try await auth.registerWithEmail(
          email: email, password: password, timezone: timezone, code: code)
      }
      return try await auth.registerWithEmail(email: email, password: password, timezone: timezone)
    }
    if code != nil, result != nil { recordAuth(register: true, phone: false) }
    if let result { await timezoneStore.saveReportedIdentifier(timezone, for: result.user.id) }
  }

  public func loginWithEmail(email: String, password: String) async throws {
    let result = try await authenticate {
      try await auth.loginWithEmail(email: email, password: password)
    }
    if result != nil { recordAuth(register: false, phone: false) }
    let timezone = currentTimezoneIdentifier()
    await reportTimezoneAfterLoginIfNeeded(result: result, timezone: timezone)
  }

  private func reportTimezoneAfterLoginIfNeeded(result: AuthResult?, timezone: String) async {
    guard let result else { return }
    await reportTimezoneIfNeeded(
      userID: result.user.id,
      accessToken: result.accessToken,
      generation: currentSessionGeneration(),
      timezone: timezone
    )
  }

  public func requestSignupCode(email: String) async throws {
    try await auth.requestSignupCode(email: email)
  }

  public func requestPasswordReset(email: String) async throws {
    try await auth.requestPasswordReset(email: email)
  }

  public func resetPassword(email: String, code: String, newPassword: String) async throws {
    try await auth.resetPassword(email: email, code: code, newPassword: newPassword)
  }

  public func applicationDidBecomeActive() async {
    guard reportsTimezoneOnBootstrap, case .authenticated(let user) = state else { return }
    let generation = currentSessionGeneration()
    guard let accessToken = try? await accessToken(), isCurrentSession(generation) else { return }
    await reportTimezoneIfNeeded(
      userID: user.id,
      accessToken: accessToken,
      generation: generation
    )
  }

  func reportTimezoneIfNeeded(
    userID: UUID,
    accessToken: String,
    generation: UInt,
    timezone: String? = nil
  ) async {
    let timezone = timezone ?? currentTimezoneIdentifier()
    let lastReportedTimezone = await timezoneStore.lastReportedIdentifier(for: userID)
    guard
      isCurrentSession(generation),
      case .authenticated(let currentUser) = state,
      currentUser.id == userID,
      lastReportedTimezone != timezone
    else { return }
    let report = TimezoneReport(userID: userID, identifier: timezone)
    guard timezoneReportsInFlight.insert(report).inserted else { return }
    defer { timezoneReportsInFlight.remove(report) }
    do {
      try await auth.updateTimezone(timezone, accessToken: accessToken)
      guard
        isCurrentSession(generation),
        case .authenticated(let currentUser) = state,
        currentUser.id == userID
      else { return }
      await timezoneStore.saveReportedIdentifier(timezone, for: userID)
    } catch {
      Self.logger.warning("timezone_update_failed \(String(describing: error))")
    }
  }

  @discardableResult
  func authenticate(
    using operation: () async throws -> AuthResult
  ) async throws -> AuthResult? {
    // Stay in `.anonymous` while the attempt is
    // in flight: flipping to `.authenticating` swaps RootView away from the
    // login screen, so a failure remounts GlobalLoginView and silently drops
    // the error toast (2026-08-16 device smoke). The Global login buttons show
    // their own progress state; only success changes the session state.
    let generation = beginSessionTransition()
    await tokenStore.clear()
    guard isCurrentSession(generation) else { throw CancellationError() }
    do {
      let result = try await operation()
      return try await establishSession(result, generation: generation, confirmsPrivacy: true)
    } catch {
      guard isCurrentSession(generation) else { throw error }
      await tokenStore.clear()
      guard isCurrentSession(generation) else { throw error }
      noteSuspension(error)
      throw error
    }
  }
}

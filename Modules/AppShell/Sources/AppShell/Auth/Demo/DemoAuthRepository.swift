import CoreModels
import Foundation
import Networking

@available(iOS 17.0, macOS 14.0, *)
public actor DemoAuthRepository: AuthRepository, StudentPhoneRepository {
  private var user: User
  private let phoneDemo: Bool

  public init(user: User = DemoUserSeed.coach, phoneDemo: Bool = false) {
    self.phoneDemo = phoneDemo
    var seed = user
    if phoneDemo {
      seed.phone = "lin@example.com"
      seed.name = nil
    }
    self.user = seed
  }

  public func signup(phone: String, password: String, role: UserRole) async throws -> AuthResult {
    fixedResult()
  }

  public func login(phone: String, password: String) async throws -> AuthResult {
    if phoneDemo { user.phone = "+86" + phone }
    return fixedResult()
  }

  public func refresh(refreshToken: String) async throws -> TokenPair {
    TokenPair(
      accessToken: DemoUserSeed.accessToken,
      refreshToken: DemoUserSeed.refreshToken
    )
  }

  public func fetchChallenge() async throws -> AuthChallenge {
    AuthChallenge(
      nonce: "demo-challenge",
      expiresAt: Date().addingTimeInterval(10 * 60)
    )
  }

  public func signInWithApple(
    identityToken: String,
    nonce: String,
    authorizationCode: String?,
    timezone: String
  ) async throws -> AuthResult {
    fixedResult()
  }

  public func signInWithGoogle(idToken: String, timezone: String) async throws -> AuthResult {
    fixedResult()
  }

  public func registerWithEmail(
    email: String,
    password: String,
    timezone: String
  ) async throws -> AuthResult {
    fixedResult()
  }

  public func loginWithEmail(email: String, password: String) async throws -> AuthResult {
    if phoneDemo {
      user.phone = email
      user.hasPassword = true
    }
    return fixedResult()
  }

  public func requestSignupCode(email: String) async throws {}

  public func registerWithEmail(email: String, password: String, timezone: String, code: String)
    async throws -> AuthResult
  {
    try await loginWithEmail(email: email, password: password)
  }

  public func requestPasswordReset(email: String) async throws {}

  public func resetPassword(email: String, code: String, newPassword: String) async throws {}

  public func updateTimezone(_ timezone: String, accessToken: String) async throws {}

  private func fixedResult() -> AuthResult {
    AuthResult(
      user: user,
      accessToken: DemoUserSeed.accessToken,
      refreshToken: DemoUserSeed.refreshToken
    )
  }
}

extension DemoAuthRepository {
  public func phoneEnabled() async throws -> Bool? { phoneDemo }

  public func accountInfo(token: String) async throws -> StudentAccountInfo {
    let email = user.phone.contains("@") ? user.phone : nil
    return StudentAccountInfo(
      id: user.id, phone: email == nil ? user.phone : nil, email: email,
      hasPassword: user.hasPassword, name: user.name)
  }

  public func sendCode(phone: String, purpose: StudentCodePurpose) async throws {
    if purpose == .register && phone == user.phone {
      throw AuthRepositoryError.backend(statusCode: 409, code: .studentPhoneTaken, issues: [])
    }
  }

  public func authenticate(phone: String, code: String, registrationTimezone: String?)
    async throws -> AuthResult
  {
    if phone != user.phone || registrationTimezone != nil {
      user.hasPassword = registrationTimezone == nil
    }
    user.phone = phone
    return fixedResult()
  }

  public func recover(phone: String, code: String, password: String) async throws {
    user.phone = phone
    user.hasPassword = true
  }

  public func sendAccountCode(_ purpose: AccountCodePurpose, token: String) async throws {}

  public func savePhone(_ phone: String, code: String, proof: PhoneProof?, token: String)
    async throws -> String
  {
    user.phone = phone
    return phone
  }

  public func setPassword(_ password: String, token: String) async throws {
    user.hasPassword = true
  }
}

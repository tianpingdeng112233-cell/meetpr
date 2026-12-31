import CoreModels
import Foundation
import Networking
import StudentKit
import Testing

@testable import AppShell

@MainActor
struct StudentPhoneTests {
  let number = "13800138000"
  let secret = "example123"

  @Test func passwordRoutesOnlyMainlandNumbersOnChinaTrack() async throws {
    let repo = InMemoryAuthRepository()
    let original = try await repo.signup(phone: number, password: secret, role: .coachedStudent)
    let session = Session(auth: repo, tokenStore: InMemoryTokenStore())
    for track in [MeetPRBuildTrack.global, .china] {
      let model = GlobalLoginViewModel(buildTrack: track)
      model.email = number
      model.password = secret
      model.hasAgreed = true
      #expect(model.canSubmitEmail == (track == .china))
      await model.signInWithEmail(using: session)
      if track == .global { #expect(session.state == .anonymous) }
    }
    #expect(session.state == .authenticated(original.user))
  }
}

extension StudentPhoneTests {
  @Test func registrationRequiresConsentAndReturnsToSameAccount() async throws {
    let session = Session(
      auth: DemoAuthRepository(user: DemoUserSeed.coachedStudent, phoneDemo: true),
      tokenStore: InMemoryTokenStore())
    await session.phoneFeature.load(session.auth)
    let model = StudentPhoneModel(.register)
    model.account = number
    await model.send(using: session)
    #expect(model.needsConsent && !model.sent)
    model.agreed = true
    await model.send(using: session)
    #expect(model.remaining == 60)
    model.code = "123456"
    #expect(await model.submit(using: session))
    let registered = try await session.currentUser()
    #expect(registered.phone == "+86" + number)
    #expect(!registered.hasPassword)
    await session.logout()
    let login = StudentPhoneModel(.login)
    login.account = number
    login.agreed = true
    await login.send(using: session)
    login.code = "111222"
    #expect(await login.submit(using: session))
    #expect(try await session.currentUser().id == registered.id)
  }

  @Test func resetAndChangeClearReceiptOnEdit() async {
    let session = Session(
      auth: DemoAuthRepository(user: DemoUserSeed.coachedStudent, phoneDemo: true),
      tokenStore: InMemoryTokenStore())
    var now = Date()
    let reset = StudentPhoneModel(.reset, now: { now })
    reset.account = number
    await reset.send(using: session)
    #expect(reset.remaining == 60)
    now.addTimeInterval(60)
    reset.tick()
    #expect(reset.canSend && reset.sent)
    reset.code = "654321"
    reset.password = secret
    #expect(await reset.submit(using: session))
    reset.account = "lin@example.com"
    #expect(reset.code.isEmpty && !reset.sent)
    await reset.send(using: session)
    #expect(reset.sent)
    reset.code = "123456"
    #expect(await reset.submit(using: session))
  }

  @Test(arguments: [StudentCodePurpose.login, .register, .reset])
  func unregisteredAndTakenStayInline(purpose: StudentCodePurpose) async {
    let api = APIClient { request in
      #expect(request.url?.path == "/auth/student/sms")
      let taken = purpose == .register
      return APIResponse(
        data: try AuthTestSupport.errorData(
          code: taken ? "STUDENT_PHONE_TAKEN" : "STUDENT_NOT_FOUND"),
        statusCode: taken ? 409 : 404)
    }
    let session = Session(
      auth: NetworkingAuthRepository(api: api), tokenStore: InMemoryTokenStore())
    let form = StudentPhoneModel(
      purpose == .register ? .register : purpose == .login ? .login : .reset)
    form.account = number
    form.agreed = true
    await form.send(using: session)
    #expect(form.conflict == (purpose == .register ? .studentPhoneTaken : .studentNotFound))
    #expect(!form.sent && form.account == number)
    form.account = "13800138001"
    #expect(form.conflict == nil && form.error == nil)
  }
}

extension StudentPhoneTests {
  @Test func configDistinguishesMissingFieldFromFailureAndSkipsGlobal() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    func repository(_ json: String?) -> NetworkingAuthRepository {
      NetworkingAuthRepository(
        api: APIClient { request in
          #expect(request.url?.path == "/app/config")
          guard let json else { throw URLError(.notConnectedToInternet) }
          return APIResponse(data: Data(json.utf8), statusCode: 200)
        })
    }
    let china = StudentPhoneFeature(track: .china, defaults: defaults)
    #expect(china.enabled)
    await china.load(repository(nil))
    #expect(china.enabled)
    await china.load(repository("{}"))
    #expect(!china.enabled)
    await china.load(repository(#"{"studentPhoneAuth":false}"#))
    let next = StudentPhoneFeature(track: .china, defaults: defaults)
    #expect(!next.enabled)
    await next.load(repository(nil))
    #expect(!next.enabled)
    await next.load(repository(#"{"studentPhoneAuth":true}"#))
    #expect(next.enabled)
    await next.load(repository("{}"))
    #expect(next.enabled)
    let global = StudentPhoneFeature(track: .global, defaults: defaults)
    await global.load(
      NetworkingAuthRepository(
        api: APIClient { _ in
          Issue.record("Global requested phone configuration")
          throw CancellationError()
        }))
    #expect(!global.enabled)
  }

  @Test func missingPasswordDefaultsTrueAndFailedMeDoesNotPrompt() async throws {
    let user = AuthTestSupport.user(role: .selfTrainStudent, phone: "lin@example.com")
    let api = APIClient { request in
      #expect(request.url?.path == "/me")
      let json = """
        {"user":{"id":"\(user.id)","phone":"+8613800138000","name":"Lin"}}
        """
      return APIResponse(data: Data(json.utf8), statusCode: 200)
    }
    let store = InMemoryTokenStore(access: "fixture", refresh: "refresh", user: user)
    let session = Session(auth: NetworkingAuthRepository(api: api), tokenStore: store)
    session.state = .authenticated(user)
    var rotations = 0
    session.analyticsIdentityChanged = { rotations += 1 }
    let profile = try #require(await session.refreshStudentAccount())
    #expect(rotations == 0)
    #expect(profile.hasPassword)
    #expect(profile.studentDisplayName == "Lin")
    #expect(await store.cachedUser()?.phone == "+86" + number)
    let offline = Session(
      auth: NetworkingAuthRepository(
        api: APIClient { _ in throw URLError(.notConnectedToInternet) }),
      tokenStore: store)
    offline.state = .authenticated(user)
    #expect(await offline.refreshStudentAccount() == nil)
    #expect(offline.state == .authenticated(user))
  }

  @Test(arguments: [true, false])
  func linkChangeAndSetPasswordPersistWithoutLogout(hasPassword: Bool) async throws {
    let store = InMemoryTokenStore()
    let repo = DemoAuthRepository(user: DemoUserSeed.coachedStudent, phoneDemo: true)
    let session = Session(auth: repo, tokenStore: store)
    await session.phoneFeature.load(repo)
    if hasPassword {
      try await session.loginWithEmail(email: "lin@example.com", password: secret)
      let bind = StudentPhoneModel(.bind)
      bind.account = number
      await bind.send(using: session)
      bind.code = "123456"
      #expect(await bind.submit(using: session))
    } else {
      try await session.signInByCode(phone: "+86" + number, code: "654321", register: true)
    }
    let original = try #require(await store.cachedUser())
    #expect(original.phone == "+86" + number)
    let change = StudentPhoneModel(.change, hasPassword: hasPassword)
    change.account = "13800138001"
    await change.send(using: session)
    change.code = "123456"
    #expect(!change.canSubmit)
    if hasPassword {
      change.password = secret
    } else {
      let current = try #require(change.current)
      await current.send(using: session)
      current.code = "654321"
      #expect(current.sent && change.sent)
    }
    #expect(await change.submit(using: session))
    #expect(await store.cachedUser()?.phone == "+8613800138001")
    if !hasPassword {
      let set = StudentPhoneModel(.setPassword)
      set.password = secret
      #expect(!set.canSubmit)
      set.confirmation = secret
      #expect(await set.submit(using: session))
    }
    let restored = Session(auth: repo, tokenStore: store)
    await restored.bootstrap()
    let saved = try await restored.currentUser()
    #expect(saved.id == original.id && saved.hasPassword)
    #expect(saved.studentDisplayName == "138****8001")
  }
}

extension StudentPhoneTests {
  @Test func registrationSkipsOnlyItsOwnLaunchAndLoginRechecksMe() async throws {
    let repo = DemoAuthRepository(user: DemoUserSeed.coachedStudent, phoneDemo: true)
    let store = InMemoryTokenStore()
    let session = Session(auth: repo, tokenStore: store)
    await session.phoneFeature.load(repo)
    let account = PhoneAccount()
    #expect(account.status == .checking)
    try await session.registerWithEmail(
      email: "lin@example.com", password: secret, code: "123456")
    await session.preparePhoneAccount(account)
    #expect(account.status == .ready && !account.needsPrompt)
    let next = Session(auth: repo, tokenStore: store)
    await next.bootstrap()
    await next.phoneFeature.load(repo)
    await next.preparePhoneAccount(account)
    #expect(account.needsPrompt)
    await next.logout()
    try await next.loginWithEmail(email: "lin@example.com", password: secret)
    await next.preparePhoneAccount(account)
    #expect(account.needsPrompt)
    await next.logout()
    try await next.signInByCode(phone: "+86" + number, code: "123456", register: true)
    await next.preparePhoneAccount(account)
    #expect(!account.hasPassword && !account.needsPrompt)
    #expect(account.masked == "138****8000")
  }
}

extension StudentPhoneTests {
  @Test(arguments: [true, false])
  func missingMeRecoversWithoutPrompt(onForeground: Bool) async throws {
    let user = AuthTestSupport.user(role: .coachedStudent, phone: "lin@example.com")
    let responses = AccountResponses(id: user.id)
    let repo = NetworkingAuthRepository(
      api: APIClient { request in
        if request.url?.path == "/app/config" {
          return APIResponse(data: Data(#"{"studentPhoneAuth":true}"#.utf8), statusCode: 200)
        }
        #expect(request.url?.path == "/me")
        return try await responses.next()
      })
    let store = InMemoryTokenStore(access: "fixture", refresh: "refresh", user: user)
    let session = Session(auth: repo, tokenStore: store)
    session.state = .authenticated(user)
    let account = PhoneAccount()
    let domain = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    session.phoneFeature = StudentPhoneFeature(track: .china, defaults: defaults)
    await session.phoneFeature.load(repo)
    await session.preparePhoneAccount(account)
    #expect(account.status == .unavailable && !account.needsPrompt)
    if onForeground {
      await account.retryIfNeeded()
    } else {
      await account.retry?()
    }
    #expect(account.status == .ready && !account.needsPrompt)
    #expect(account.masked == nil && account.hasPassword)
  }

  @Test func smsErrorsAreLocalizedAndEditingClearsThem() async {
    for (status, reason, key) in [
      (429, "SMS_RATE_LIMITED", "smsLimited"), (502, "SMS_SEND_FAILED", "smsFailed"),
      (422, "INVALID_OTP", "invalidOTP"),
    ] {
      let repo = NetworkingAuthRepository(
        api: APIClient { _ in
          APIResponse(data: try AuthTestSupport.errorData(code: reason), statusCode: status)
        })
      let session = Session(auth: repo, tokenStore: InMemoryTokenStore())
      let form = StudentPhoneModel(.login)
      form.account = number
      form.code = "123456"
      #expect(await form.submit(using: session) == false)
      #expect(form.needsConsent && form.error == nil)
      form.agreed = true
      if status == 422 {
        #expect(await form.submit(using: session) == false)
        #expect(form.invalidCode)
      } else {
        await form.send(using: session)
      }
      #expect(form.error == phoneText(key))
      form.account = "13800138001"
      #expect(form.error == nil && form.code.isEmpty && form.remaining == 0)
    }
  }
}

private actor AccountResponses {
  let id: UUID
  var failed = false

  init(id: UUID) { self.id = id }

  func next() throws -> APIResponse {
    if !failed {
      failed = true
      throw URLError(.notConnectedToInternet)
    }
    let body = """
      {"user":{"id":"\(id)","email":"lin@example.com","phone":null}}
      """
    return APIResponse(data: Data(body.utf8), statusCode: 200)
  }
}

extension StudentPhoneTests {
  @Test func globalDoesNotExposeStudentSMSErrors() {
    let error = AuthRepositoryError.backend(statusCode: 404, code: .studentNotFound, issues: [])
    #expect(
      GlobalAuthErrorMessage.message(for: error, buildTrack: .global)
        == EmailAuthStrings.text("auth.unavailable", track: .global))
  }

  @Test func legacyStudentResetsByTextAndLogsInWithNewPassword() async throws {
    let api = APIClient { request in
      let data = try #require(request.httpBody)
      let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: String])
      #expect(json["phone"] == "+8613800138000")
      switch request.url?.path {
      case "/auth/student/sms":
        #expect(json["purpose"] == "reset")
      case "/auth/student/reset-password":
        #expect(json["code"] == "654321" && json["password"] == "example123")
      case "/auth/login":
        #expect(json["password"] == "example123")
        return APIResponse(
          data: try AuthTestSupport.authResultData(phone: "+8613800138000", role: .coachedStudent),
          statusCode: 200)
      default: Issue.record("Unexpected authentication request")
      }
      return APIResponse(data: Data(), statusCode: 204)
    }
    let session = Session(
      auth: NetworkingAuthRepository(api: api), tokenStore: InMemoryTokenStore())
    let reset = StudentPhoneModel(.reset)
    reset.account = number
    await reset.send(using: session)
    #expect(reset.sent)
    reset.code = "654321"
    reset.password = secret
    #expect(await reset.submit(using: session))
    let login = GlobalLoginViewModel(buildTrack: .china)
    login.email = number
    login.password = secret
    login.hasAgreed = true
    await login.signInWithEmail(using: session)
    #expect(try await session.currentUser().id == AuthTestSupport.user().id)
  }

  @Test func takenNumberOffersSupportAndPreservesCurrentAccount() async throws {
    let user = AuthTestSupport.user(role: .coachedStudent, phone: "lin@example.com")
    let api = APIClient { request in
      #expect(request.url?.path == "/me/phone/sms")
      return APIResponse(
        data: try AuthTestSupport.errorData(code: "STUDENT_PHONE_TAKEN"), statusCode: 409)
    }
    let store = InMemoryTokenStore(access: "fixture", refresh: "refresh", user: user)
    let session = Session(auth: NetworkingAuthRepository(api: api), tokenStore: store)
    session.state = .authenticated(user)
    let model = StudentPhoneModel(.bind)
    model.account = number
    await model.send(using: session)
    #expect(model.conflict == .studentPhoneTaken && model.error == phoneText("occupied"))
    #expect(!model.sent && !model.canSubmit)
    #expect(try await session.currentUser() == user)
    #expect(await store.cachedUser() == user)
  }
}

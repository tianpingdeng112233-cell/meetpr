import CoreModels
import Foundation
import Networking
import StudentKit
import Testing

@testable import AppShell

@MainActor
struct StudentPhoneRepairTests {
  @Test func successfulLoginStartsFreshLaunchButBootstrapDoesNot() async throws {
    let repo = DemoAuthRepository(user: DemoUserSeed.coachedStudent, phoneDemo: true)
    let store = InMemoryTokenStore()
    let original = Session(auth: repo, tokenStore: store)
    var starts = 0
    original.onStudentLogin = { starts += 1 }
    try await original.loginWithEmail(email: "lin@example.com", password: "example123")
    #expect(starts == 1)
    let next = Session(auth: repo, tokenStore: store)
    next.onStudentLogin = { starts += 1 }
    await next.bootstrap()
    #expect(starts == 1)
    await next.logout()
    await next.phoneFeature.load(repo)
    try await next.signInByCode(phone: "+8613800138000", code: "123456", register: false)
    #expect(starts == 2)
  }

  @Test func existingChinaPasswordsMeasureUTF16AndUTF8() {
    let login = GlobalLoginViewModel(buildTrack: .china)
    let global = GlobalLoginViewModel(buildTrack: .global)
    login.email = "lin@example.com"
    global.email = login.email
    let change = StudentPhoneModel(.change)
    change.account = "13800138000"
    change.code = "123456"
    let create = StudentPhoneModel(.setPassword)
    for (value, allowed) in [
      ("😀😀😀😀", true), ("😀😀😀a", false),
      (String(repeating: "中", count: 24), true), (String(repeating: "中", count: 25), false),
    ] {
      login.password = value
      global.password = value
      change.password = value
      create.password = value
      create.confirmation = value
      #expect(login.canSubmitEmail == allowed)
      #expect(change.canSubmit == allowed)
      #expect(global.canSubmitEmail == (value.count >= 8 && value.utf8.count <= 72))
      #expect(create.canSubmit == global.canSubmitEmail)
    }
  }

  @Test(arguments: ["INVALID_CURRENT_OTP", "PASSWORD_MISMATCH"])
  func changeHighlightsOnlyTheRejectedProof(reason: String) async throws {
    let session = try await fixture(
      error: reason, status: reason == "PASSWORD_MISMATCH" ? 403 : 422)
    let form = StudentPhoneModel(.change, hasPassword: reason == "PASSWORD_MISMATCH")
    form.account = "13800138000"
    form.code = "123456"
    form.current?.code = "654321"
    form.password = "example123"
    #expect(await form.submit(using: session) == false)
    #expect(!form.invalidRecipient && form.error == nil && !form.invalidCode)
    if let old = form.current {
      #expect(old.invalidCode && old.error == phoneText("invalidOTP"))
      old.code = "111111"
      #expect(old.error == nil)
    } else {
      #expect(form.passwordError == phoneText("wrongPassword"))
      form.password = "example456"
      #expect(form.passwordError == nil)
    }
  }

  @Test(arguments: [
    "PASSWORD_ALREADY_SET", "PHONE_ALREADY_BOUND", "PHONE_NOT_BOUND", "PASSWORD_MISMATCH",
  ])
  func staleAccountRefreshesAndDismisses(reason: String) async throws {
    let session = try await fixture(error: reason, status: 409)
    let account = PhoneAccount()
    account.status = .ready
    account.hasPassword = false
    account.masked = reason == "PHONE_NOT_BOUND" ? "138****8000" : nil
    let mode: StudentPhoneModel.Mode
    switch reason {
    case "PASSWORD_ALREADY_SET":
      mode = .setPassword
      account.dialog = .setPassword
    case "PHONE_ALREADY_BOUND":
      mode = .bind
      account.dialog = .bind
    default:
      mode = .change
      account.dialog = .change
    }
    let form = StudentPhoneModel(mode, hasPassword: false, profile: account)
    form.account = "13800138000"
    form.password = "example123"
    form.confirmation = form.password
    form.code = "123456"
    if let old = form.current {
      await old.send(using: session)
    } else {
      #expect(await form.submit(using: session) == false)
    }
    #expect(account.dialog == nil && account.status == .ready)
    #expect(account.toast == phoneText("accountChanged"))
    #expect(account.hasPassword && !account.needsPrompt)
    #expect(account.masked == (reason == "PHONE_NOT_BOUND" ? nil : "138****8001"))
    #expect(
      try await session.currentUser().phone
        == (reason == "PHONE_NOT_BOUND"
          ? "lin@example.com" : "+8613800138001"))
  }

  @Test func resetHighlightsUnknownNumberUntilEdited() async throws {
    let session = try await fixture(error: "STUDENT_NOT_FOUND", status: 404)
    let reset = StudentPhoneModel(.reset)
    reset.account = "13800138000"
    await reset.send(using: session)
    #expect(reset.invalidRecipient && reset.conflict == .studentNotFound)
    reset.account = "lin@example.com"
    #expect(!reset.invalidRecipient && reset.conflict == nil)
  }

  @Test(arguments: [true, false])
  func lateConfigOnlySwitchesUntouchedForms(enabled: Bool) {
    let login = GlobalLoginViewModel(buildTrack: .china)
    let register = GlobalRegisterViewModel(buildTrack: .china)
    let recovery = GlobalForgotPasswordViewModel(buildTrack: .china)
    login.password = "x"
    register.confirmPassword = "y"
    recovery.email = "z"
    for (purpose, emailInput) in [
      (StudentPhoneModel.Mode.login, login.hasInput),
      (.register, register.hasInput), (.reset, recovery.hasInput),
    ] {
      let phone = StudentPhoneModel(purpose)
      var mode = PhoneFormMode()
      mode.update(enabled: !enabled, hasInput: phone.hasInput)
      #expect(mode.offersPhone(enabled: enabled) == enabled)
      if enabled { phone.account = "1" }
      mode.update(enabled: enabled, hasInput: enabled ? phone.hasInput : emailInput)
      phone.account = ""
      mode.update(enabled: !enabled, hasInput: false)
      #expect(!mode.offersPhone(enabled: !enabled))
      mode.unlock()
      #expect(mode.offersPhone(enabled: true))
    }
  }

  private func fixture(error: String, status: Int) async throws -> Session {
    let user = AuthTestSupport.user(role: .coachedStudent, phone: "lin@example.com")
    let repo = NetworkingAuthRepository(
      api: APIClient { request in
        switch request.url?.path {
        case "/app/config":
          return APIResponse(data: Data(#"{"studentPhoneAuth":true}"#.utf8), statusCode: 200)
        case "/me":
          let phone = error == "PHONE_NOT_BOUND" ? "null" : #""+8613800138001""#
          let body = """
            {"user":{"id":"\(user.id)","phone":\(phone),
            "email":"lin@example.com","hasPassword":true}}
            """
          return APIResponse(data: Data(body.utf8), statusCode: 200)
        default:
          return APIResponse(data: try AuthTestSupport.errorData(code: error), statusCode: status)
        }
      })
    let store = InMemoryTokenStore(access: "fixture", refresh: "refresh", user: user)
    let session = Session(auth: repo, tokenStore: store)
    session.state = .authenticated(user)
    let domain = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    session.phoneFeature = StudentPhoneFeature(track: .china, defaults: defaults)
    await session.phoneFeature.load(repo)
    return session
  }
}

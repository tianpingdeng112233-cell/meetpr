import Testing
import ViewInspector

@testable import AppShell

@MainActor
@available(iOS 17.0, macOS 14.0, *)
@Test func authFlowStartsAtLogin() throws {
  let session = Session(auth: InMemoryAuthRepository(), tokenStore: InMemoryTokenStore())
  let sut = AuthFlowView().environment(session)
  let inspected = try sut.inspect()

  #expect(throws: Never.self) {
    try inspected.find(viewWithAccessibilityIdentifier: "china.phone")
  }
  #expect(throws: (any Error).self) {
    try inspected.find(viewWithAccessibilityIdentifier: "global.login.apple")
  }
}

@MainActor
@Test func disabledChinaAndGlobalKeepPhoneCodeOutOfForms() async throws {
  let session = Session(
    auth: DemoAuthRepository(user: DemoUserSeed.coachedStudent), tokenStore: InMemoryTokenStore())
  await session.phoneFeature.load(session.auth)
  let password = try GlobalLoginView(buildTrack: .china).environment(session).inspect()
  #expect(throws: Never.self) {
    try password.find(viewWithAccessibilityIdentifier: "global.login.email")
  }
  #expect(throws: (any Error).self) {
    try password.find(viewWithAccessibilityIdentifier: "china.phone")
  }
  let email = try GlobalRegisterView(buildTrack: .china).environment(session).inspect()
  #expect(throws: Never.self) {
    try email.find(viewWithAccessibilityIdentifier: "global.register.email")
  }
  let demo = DemoAuthRepository(user: DemoUserSeed.coachedStudent, phoneDemo: true)
  await session.phoneFeature.load(demo)
  let global = try GlobalLoginView(buildTrack: .global).environment(session).inspect()
  #expect(throws: (any Error).self) {
    try global.find(viewWithAccessibilityIdentifier: "phone.send")
  }
  let registration = try GlobalRegisterView(buildTrack: .global).environment(session).inspect()
  #expect(throws: (any Error).self) {
    try registration.find(viewWithAccessibilityIdentifier: "china.phone")
  }
}

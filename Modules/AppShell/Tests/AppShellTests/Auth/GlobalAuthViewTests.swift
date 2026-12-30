import AuthenticationServices
import Foundation
import Networking
import SwiftUI
import Testing
import ViewInspector

@testable import AppShell

/// Pins the focus-to-scroll wiring; keyboard geometry still needs simulator verification.
@MainActor
@available(iOS 17.0, macOS 14.0, *)
@Test(arguments: [MeetPRBuildTrack.china, .global])
func emailAuthFormsExposeFocusedFieldsAsScrollTargets(track: MeetPRBuildTrack) throws {
  try expectAuthScrollTargets(
    GlobalLoginView(viewModel: GlobalLoginViewModel(buildTrack: track)),
    identifiers: ["global.login.email", "global.login.password"]
  )
  try expectAuthScrollTargets(
    GlobalRegisterView(viewModel: GlobalRegisterViewModel(buildTrack: track)),
    identifiers: track == .china
      ? [
        "global.register.email", "china.register.code", "global.register.password",
        "china.register.confirmPassword",
      ] : ["global.register.email", "global.register.password"]
  )
  try expectAuthScrollTargets(
    GlobalForgotPasswordView(buildTrack: track, onPasswordReset: {}),
    identifiers: ["global.forgot.email"]
  )
  let reset = GlobalForgotPasswordViewModel(buildTrack: track)
  reset.step = .reset
  try expectAuthScrollTargets(
    GlobalForgotPasswordView(viewModel: reset, onPasswordReset: {}),
    identifiers: ["global.forgot.code", "global.forgot.password"]
  )
}

@MainActor
@available(iOS 17.0, macOS 14.0, *)
private func expectAuthScrollTargets<Content: View>(
  _ view: Content, identifiers: [String]
) throws {
  let session = Session(auth: InMemoryAuthRepository(), tokenStore: InMemoryTokenStore())
  let inspected = try view.environment(session).inspect()
  let scroll = try inspected.find(ViewType.ScrollViewReader.self)
  for identifier in identifiers {
    #expect(
      try scroll.find(viewWithAccessibilityIdentifier: identifier).id() as? String == identifier
    )
  }
}

@MainActor
@available(iOS 17.0, macOS 14.0, *)
@Test func chinaLoginAccountPlaceholderAcceptsPhoneOrEmail() throws {
  let session = Session(auth: InMemoryAuthRepository(), tokenStore: InMemoryTokenStore())
  let inspected = try GlobalLoginView(viewModel: GlobalLoginViewModel(buildTrack: .china))
    .environment(session).inspect()
  let prompt = try inspected.find(viewWithAccessibilityIdentifier: "global.login.email")
    .find(ViewType.TextField.self).prompt().string()
  for (language, expected) in [
    ("zh-Hans", "手机号 / 邮箱"), ("zh-Hant", "手機號碼 / 電子郵件"), ("en", "Phone number / Email"),
  ] {
    let placeholder = try LocalizationCatalogTestSupport.source(
      prompt, key: "auth.accountPlaceholder", language: language)
    #expect(placeholder == expected)
  }
}

@MainActor
@available(iOS 17.0, macOS 14.0, *)
@Test func chinaLoginUsesAccountAndBottomRegistrationLink() throws {
  let session = Session(auth: InMemoryAuthRepository(), tokenStore: InMemoryTokenStore())
  let inspected = try GlobalLoginView(viewModel: GlobalLoginViewModel(buildTrack: .china))
    .environment(session).inspect()
  let rendered = inspected.findAll(ViewType.Text.self).compactMap { try? $0.string() }
  for key in ["auth.account", "auth.forgotLink", "auth.noAccount", "auth.signUp"] {
    #expect(rendered.contains(EmailAuthStrings.text(key, track: .china)))
  }
  let linkLabels = try inspected.findAll(ViewType.NavigationLink.self).flatMap {
    try $0.labelView().findAll(ViewType.Text.self).map { try $0.string() }
  }
  #expect(
    linkLabels
      == ["auth.forgotLink", "auth.noAccount", "auth.signUp"].map {
        EmailAuthStrings.text($0, track: .china)
      })
  #expect(!rendered.contains("Meet Your\nPR Here."))
}

@MainActor
@available(iOS 17.0, macOS 14.0, *)
@Test func globalLoginPlacesEmailAndLinksBeforeSocialSignIn() throws {
  let session = Session(auth: InMemoryAuthRepository(), tokenStore: InMemoryTokenStore())
  let inspected = try GlobalLoginView().environment(session).inspect()
  let labels = [
    "EMAIL", "PASSWORD", "Forgot password?", "Sign in",
    "I have read and agree to the Terms of Service and Privacy Policy", "or",
    "Continue with Google", "Don’t have an account?", "Sign up",
  ]
  let rendered = inspected.findAll(ViewType.Text.self).compactMap { try? $0.string() }
  var seen = Set<String>()
  #expect(rendered.filter { labels.contains($0) && seen.insert($0).inserted } == labels)
  let channels = [
    "global.login.email", "global.login.password", "global.login.submit",
    "global.login.apple", "global.login.google",
  ]
  let renderedChannels = inspected.findAll { view in
    channels.contains((try? view.accessibilityIdentifier()) ?? "")
  }.compactMap { try? $0.accessibilityIdentifier() }
  #expect(renderedChannels == channels)
}

@MainActor
@available(iOS 17.0, macOS 14.0, *)
@Test func globalLoginRendersThreeEnglishChannelsAndPrivacyLink() throws {
  let session = Session(auth: InMemoryAuthRepository(), tokenStore: InMemoryTokenStore())
  let inspected = try GlobalLoginView().environment(session).inspect()
  let renderedText = inspected.findAll(ViewType.Text.self).compactMap { try? $0.string() }
  let consent = try inspected.find(
    text: "I have read and agree to the Terms of Service and Privacy Policy"
  ).attributedString()
  let links = consent.runs.compactMap {
    $0[AttributeScopes.FoundationAttributes.LinkAttribute.self]
  }.filter { $0.scheme == "https" }

  #expect(!renderedText.contains("Better than\nyesterday"))
  #expect(renderedText.contains("Continue with Google"))
  #expect(renderedText.contains("or"))
  #expect(renderedText.contains("EMAIL"))
  #expect(renderedText.contains("PASSWORD"))
  #expect(renderedText.contains("Sign in"))
  #expect(renderedText.contains("Sign up"))
  #expect(renderedText.contains("Forgot password?"))
  #expect(!renderedText.contains("手机号"))
  #expect(links == [LegalLinks.terms(for: .global), LegalLinks.privacy(for: .global)])
}

@MainActor
@available(iOS 17.0, macOS 14.0, *)
@Test func authFlowRoutesGlobalTrackToGlobalLogin() throws {
  let session = Session(auth: InMemoryAuthRepository(), tokenStore: InMemoryTokenStore())
  let inspected = try AuthFlowView(buildTrack: .global).environment(session).inspect()
  let renderedText = inspected.findAll(ViewType.Text.self).compactMap { try? $0.string() }

  #expect(try inspected.find(text: "Continue with Google").string() == "Continue with Google")
  #expect(!renderedText.contains("用手机号和密码登录。"))
}

@MainActor
@available(iOS 17.0, macOS 14.0, *)
@Test func cancellingAppleSignInDoesNotShowErrorToast() async throws {
  let session = Session(auth: InMemoryAuthRepository(), tokenStore: InMemoryTokenStore())
  let viewModel = GlobalLoginViewModel()
  viewModel.hasAgreed = true
  await viewModel.prepareApple(using: session)
  viewModel.toastMessage = "Sign-in is temporarily unavailable"
  let inspected = try GlobalLoginView(viewModel: viewModel).environment(session).inspect()

  let appleButton = try inspected.find(ViewType.SignInWithAppleButton.self)
  try appleButton.tap(.failure(ASAuthorizationError(.canceled)))
  for _ in 0..<20 where viewModel.toastMessage != nil {
    await Task.yield()
  }

  #expect(viewModel.toastMessage == nil)
}

@MainActor
@available(iOS 17.0, macOS 14.0, *)
@Test func globalRegistrationHasNoRolePicker() throws {
  let session = Session(auth: InMemoryAuthRepository(), tokenStore: InMemoryTokenStore())
  let inspected = try GlobalRegisterView().environment(session).inspect()
  let renderedText = inspected.findAll(ViewType.Text.self).compactMap { try? $0.string() }

  #expect(renderedText.contains("I have read and agree to the Terms of Service and Privacy Policy"))
  #expect(renderedText.contains("Create your\naccount"))
  #expect(renderedText.contains("Create account"))
  #expect(!renderedText.contains("Coach"))
  #expect(!renderedText.contains("Self train"))
}

@MainActor
@available(iOS 17.0, macOS 14.0, *)
@Test func forgotPasswordStartsAtEmailStep() throws {
  let session = Session(auth: InMemoryAuthRepository(), tokenStore: InMemoryTokenStore())
  let inspected = try GlobalForgotPasswordView(onPasswordReset: {}).environment(session).inspect()
  let renderedText = inspected.findAll(ViewType.Text.self).compactMap { try? $0.string() }

  #expect(renderedText.contains("Reset your\npassword"))
  #expect(renderedText.contains("Send code"))
  #expect(!renderedText.contains("Reset password"))
}

@MainActor
@available(iOS 17.0, macOS 14.0, *)
@Test func forgotPasswordResetStepRendersCodeAndNewPassword() throws {
  let session = Session(auth: InMemoryAuthRepository(), tokenStore: InMemoryTokenStore())
  let viewModel = GlobalForgotPasswordViewModel()
  viewModel.step = .reset
  let inspected = try GlobalForgotPasswordView(viewModel: viewModel, onPasswordReset: {})
    .environment(session)
    .inspect()
  let renderedText = inspected.findAll(ViewType.Text.self).compactMap { try? $0.string() }

  #expect(renderedText.contains("If an account exists, we've sent a code."))
  #expect(renderedText.contains("NEW PASSWORD"))
  #expect(renderedText.contains("Reset password"))
  #expect(throws: Never.self) {
    try inspected.find(viewWithAccessibilityIdentifier: "global.forgot.code").textField()
  }
}

@MainActor
@available(iOS 17.0, macOS 14.0, *)
@Test func forgotPasswordInvalidCodeRendersToast() async throws {
  let repository = InMemoryAuthRepository(
    forcedError: .backend(statusCode: 401, code: .invalidResetCode, issues: [])
  )
  let session = Session(auth: repository, tokenStore: InMemoryTokenStore())
  let viewModel = GlobalForgotPasswordViewModel()
  viewModel.email = "athlete@example.com"
  viewModel.code = "123456"
  viewModel.newPassword = "new-password123"
  viewModel.step = .reset

  _ = await viewModel.resetPassword(using: session)

  let inspected = try GlobalForgotPasswordView(viewModel: viewModel, onPasswordReset: {})
    .environment(session)
    .inspect()
  #expect(
    try inspected.find(viewWithAccessibilityIdentifier: "global.forgot.toast").text().string()
      == "That code is invalid or has expired"
  )
}

@MainActor
@available(iOS 17.0, macOS 14.0, *)
@Test func forgotPasswordSuccessInvokesLoginMessageCallback() async throws {
  let session = Session(auth: InMemoryAuthRepository(), tokenStore: InMemoryTokenStore())
  let viewModel = GlobalForgotPasswordViewModel()
  viewModel.email = "athlete@example.com"
  viewModel.code = "123456"
  viewModel.newPassword = "new-password123"
  viewModel.step = .reset
  let callback = PasswordResetCallbackSpy()
  let sut = GlobalForgotPasswordView(
    viewModel: viewModel,
    session: session,
    onPasswordReset: { callback.record() }
  )
  .environment(session)

  try await ViewHosting.host(sut) {
    let inspected = try sut.inspect()
    try inspected.find(viewWithAccessibilityIdentifier: "global.forgot.reset").button().tap()
    for _ in 0..<20 where !callback.wasCalled {
      await Task.yield()
    }
  }

  #expect(callback.wasCalled)
}

@MainActor
private final class PasswordResetCallbackSpy {
  private(set) var wasCalled = false

  func record() {
    wasCalled = true
  }
}

import DesignSystem
import SwiftUI

struct StudentPhoneEntry: View {
  @Bindable var model: StudentPhoneModel
  let redirect: (String) -> Void
  @Environment(Session.self) private var session

  var body: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.point18) {
      StudentPhoneFields(model: model, action: redirect)
      GlobalAuthButton(
        title: phoneText(model.mode == .register ? "registerButton" : "signIn"),
        isLoading: model.submitting, isDisabled: !model.canSubmit, isLogin: true
      ) {
        Task { await model.submit(using: session) }
      }
      .accessibilityIdentifier("china.phone.submit")
      AuthConsentRow(hasAgreed: $model.agreed, buildTrack: .china, invalid: model.needsConsent)
        .disabled(model.submitting)
        .onChange(of: model.needsConsent) {
          if model.needsConsent {
            AccessibilityNotification.Announcement(phoneText("consentRequired")).post()
          }
        }
    }
  }
}

struct StudentRecoveryView: View {
  let register: (String) -> Void
  let done: () -> Void
  @State private var model = StudentPhoneModel(.reset)
  @State private var email = GlobalForgotPasswordViewModel(buildTrack: .china)
  @State private var options = PhoneFormMode()
  @Environment(Session.self) private var session

  var body: some View {
    let enabled = session.phoneFeature.enabled
    Group {
      if options.offersPhone(enabled: enabled) {
        StudentResetForm(model: model, register: register, done: done)
      } else {
        GlobalForgotPasswordView(viewModel: email, onPasswordReset: done)
      }
    }
    .onChange(of: model.hasInput || email.hasInput, initial: true) {
      options.update(enabled: enabled, hasInput: model.hasInput || email.hasInput)
    }
  }
}

private struct StudentResetForm: View {
  @Bindable var model: StudentPhoneModel
  let register: (String) -> Void
  let done: () -> Void
  @Environment(Session.self) private var session
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    AuthFormScrollView {
      VStack(alignment: .leading, spacing: MeetPRSpacing.point18) {
        GlobalAuthHero(title: phoneText("resetTitle"))
        StudentPhoneFields(model: model) { number in
          register(number)
          dismiss()
        }
        if model.sent && model.account.contains("@") {
          Text(phoneText("resetSent")).font(.footnote).foregroundStyle(Color.MeetPR.textSecondary)
        }
        AuthSecureField(
          phoneText("newPassword"), text: $model.password,
          placeholder: phoneText("shortPassword"), usesEmailTypography: true
        )
        .authScrollTarget("global.forgot.password")
        .disabled(model.submitting)
        GlobalAuthButton(
          title: phoneText("resetButton"), isLoading: model.submitting,
          isDisabled: !model.canSubmit, isLogin: true
        ) {
          Task {
            if await model.submit(using: session) {
              done()
              dismiss()
            }
          }
        }
      }
      .padding(MeetPRSpacing.space6)
      .frame(maxWidth: 520)
    }
    .background { GlobalAuthBackground() }
    .navigationTitle(phoneText("forgotHeader"))
    .globalInlineNavigationTitle()
  }
}

/// A late "on" never replaces an email form in use. "Off" always wins, because
/// phone requests can no longer succeed.
struct PhoneFormMode {
  private var locked: Bool?

  func offersPhone(enabled: Bool) -> Bool { enabled && locked != false }

  mutating func update(enabled: Bool, hasInput: Bool) {
    if hasInput && locked == nil { locked = enabled }
  }

  mutating func unlock() { locked = nil }
}

extension GlobalLoginViewModel {
  var hasInput: Bool { !email.isEmpty || !password.isEmpty || hasAgreed }
}

extension GlobalRegisterViewModel {
  var hasInput: Bool {
    !email.isEmpty || !code.isEmpty || !password.isEmpty || !confirmPassword.isEmpty || hasAgreed
  }
}

extension GlobalForgotPasswordViewModel {
  var hasInput: Bool { !email.isEmpty || !code.isEmpty || !newPassword.isEmpty }
}

extension StudentPhoneModel {
  var hasInput: Bool { !account.isEmpty || !code.isEmpty || !password.isEmpty || agreed }
}

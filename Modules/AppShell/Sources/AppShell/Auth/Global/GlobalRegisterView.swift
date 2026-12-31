import DesignSystem
import Networking
import SwiftUI

@available(iOS 17.0, macOS 14.0, *)
public struct GlobalRegisterView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(Session.self) private var session: Session?
  @State private var viewModel: GlobalRegisterViewModel
  private let buildTrack: MeetPRBuildTrack

  @State private var sms = StudentPhoneModel(.register)
  @State private var phoneMode = true
  private var onLogin: (String) -> Void = { _ in }
  @State private var options = PhoneFormMode()
  private var offersPhone: Bool {
    buildTrack == .china && options.offersPhone(enabled: session?.phoneFeature.enabled == true)
  }

  public init(
    buildTrack: MeetPRBuildTrack = .global, number: String = "",
    onLogin: @escaping (String) -> Void = { _ in }
  ) {
    let form = StudentPhoneModel(.register)
    form.account = number
    _sms = State(initialValue: form)
    self.onLogin = onLogin
    self.buildTrack = buildTrack
    _viewModel = State(initialValue: GlobalRegisterViewModel(buildTrack: buildTrack))
  }

  init(viewModel: GlobalRegisterViewModel) {
    _phoneMode = State(initialValue: false)
    buildTrack = viewModel.buildTrack
    _viewModel = State(initialValue: viewModel)
  }

  public var body: some View {
    @Bindable var viewModel = viewModel

    AuthFormScrollView {
      VStack(alignment: .leading, spacing: 0) {
        GlobalAuthHero(title: text("auth.registerTitle"))

        if offersPhone {
          PhoneSegments(phone: $phoneMode, register: true)
            .disabled(sms.submitting || viewModel.isSubmitting)
            .padding(.top, MeetPRSpacing.space4)
        }
        if offersPhone && phoneMode {
          StudentPhoneEntry(model: sms) { number in
            onLogin(number)
            dismiss()
          }.padding(.top, MeetPRSpacing.space4)
        } else {
          VStack(alignment: .leading, spacing: MeetPRSpacing.point14) {
            if buildTrack == .global {
              Text(text("auth.registerSubtitle"))
                .font(.MeetPR.body(size: MeetPRFontMetrics.size13))
                .foregroundStyle(Color.MeetPR.textTertiary)

            }
            GlobalEmailField(
              text("auth.email"),
              text: $viewModel.email,
              placeholder: text(buildTrack == .china ? "auth.emailHint" : "auth.emailPlaceholder"),
              errorMessage: emailError,
              usesEmailTypography: buildTrack == .china
            )
            .authScrollTarget("global.register.email")
            .disabled(buildTrack == .china && viewModel.isSubmitting)

            if buildTrack == .china {
              SignupCodeField(
                viewModel: viewModel,
                onSendCode: {
                  if let session { await viewModel.sendCode(using: session) }
                },
                onSignIn: {
                  onLogin("")
                  dismiss()
                }
              )
              .authScrollTarget("china.register.code")
              .disabled(buildTrack == .china && viewModel.isSubmitting)
            }

            AuthSecureField(
              text("auth.password"),
              text: $viewModel.password,
              placeholder: text("auth.passwordPlaceholder"),
              helperText: text("auth.passwordHelper"),
              errorMessage: passwordError,
              usesEmailTypography: buildTrack == .china
            )
            .authScrollTarget("global.register.password")
            .disabled(buildTrack == .china && viewModel.isSubmitting)

            if buildTrack == .china {
              AuthSecureField(
                text("auth.confirmPassword"), text: $viewModel.confirmPassword,
                placeholder: text("auth.confirmPlaceholder"),
                errorMessage: viewModel.confirmPassword.isEmpty
                  || viewModel.confirmPassword == viewModel.password
                  ? nil : text("auth.passwordMismatch"),
                usesEmailTypography: true
              )
              .authScrollTarget("china.register.confirmPassword")
              .disabled(buildTrack == .china && viewModel.isSubmitting)
            }

            if let toastMessage = viewModel.toastMessage {
              GlobalAuthToast(message: toastMessage)
                .accessibilityIdentifier("global.register.toast")
            }

            if viewModel.shouldOfferSignIn {
              Button(text("auth.goSignIn")) {
                onLogin("")
                dismiss()
              }
              .disabled(buildTrack == .china && viewModel.isSubmitting)
              .accessibilityIdentifier("china.register.signIn")
            }

            GlobalAuthButton(
              title: text("auth.registerButton"),
              isLoading: viewModel.isSubmitting,
              isDisabled: !viewModel.canSubmit, isLogin: buildTrack == .china
            ) {
              if let session { Task { await viewModel.submit(using: session) } }
            }
            .accessibilityIdentifier("global.register.submit")

            AuthConsentRow(hasAgreed: $viewModel.hasAgreed, buildTrack: buildTrack)
              .disabled(viewModel.isSubmitting)
          }
          .padding(.top, MeetPRSpacing.space6)
        }
      }
      .padding(.horizontal, MeetPRSpacing.space6)
      .padding(.top, buildTrack == .china ? MeetPRSpacing.space5 : 44)
      .padding(.bottom, MeetPRSpacing.point26)
      .frame(maxWidth: 520, alignment: .leading)
      .frame(maxWidth: .infinity)
    }
    .background { GlobalAuthBackground() }
    .onChange(of: sms.hasInput || viewModel.hasInput, initial: true) {
      guard buildTrack == .china else { return }
      options.update(enabled: offersPhone, hasInput: sms.hasInput || viewModel.hasInput)
    }
    .navigationTitle(text("auth.createAccount"))
    .globalInlineNavigationTitle()
    .onChange(of: phoneMode) {
      if phoneMode { sms.agreed = viewModel.hasAgreed } else { viewModel.hasAgreed = sms.agreed }
    }
  }

  private var emailError: String? {
    guard !viewModel.email.isEmpty, !GlobalAuthValidation.isValidEmail(viewModel.email) else {
      return nil
    }
    return text("auth.invalidEmail")
  }

  private var passwordError: String? {
    guard
      !viewModel.password.isEmpty,
      !GlobalAuthValidation.isValidPassword(viewModel.password)
    else { return nil }
    return text("auth.invalidPassword")
  }
  private func text(_ key: String) -> String {
    EmailAuthStrings.text(key, track: buildTrack)
  }

}

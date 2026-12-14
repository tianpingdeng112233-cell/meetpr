import AuthenticationServices
import DesignSystem
import Networking
import SwiftUI

@available(iOS 17.0, macOS 14.0, *)
public struct GlobalLoginView: View {
  @Environment(Session.self) private var session: Session?
  @Environment(\.colorScheme) private var colorScheme
  @State private var viewModel: GlobalLoginViewModel
  private let buildTrack: MeetPRBuildTrack
  @State private var passwordResetMessage: String?

  public init(buildTrack: MeetPRBuildTrack = .global) {
    self.buildTrack = buildTrack
    _viewModel = State(initialValue: GlobalLoginViewModel(buildTrack: buildTrack))
  }

  init(viewModel: GlobalLoginViewModel) {
    buildTrack = viewModel.buildTrack
    _viewModel = State(initialValue: viewModel)
  }

  public var body: some View {
    @Bindable var viewModel = viewModel

    AuthFormScrollView(fillsViewport: true) {
      VStack(alignment: .leading, spacing: 0) {
        Spacer(minLength: MeetPRSpacing.space6)
        MeetPRMark(height: 144 * 605 / 2443)
          .frame(maxWidth: .infinity)
          .padding(.bottom, 44)

        VStack(alignment: .leading, spacing: 0) {
          GlobalEmailField(
            text(buildTrack == .china ? "auth.account" : "auth.email"),
            text: $viewModel.email,
            placeholder: text(
              buildTrack == .china ? "auth.accountPlaceholder" : "auth.emailPlaceholder"),
            errorMessage: emailError,
            usesEmailTypography: buildTrack == .china, isLogin: true
          )
          .authScrollTarget("global.login.email")
          .padding(.bottom, MeetPRSpacing.point18)

          AuthSecureField(
            text("auth.password"),
            text: $viewModel.password,
            placeholder: text("auth.loginPasswordPlaceholder"),
            errorMessage: passwordError,
            usesEmailTypography: buildTrack == .china, isLogin: true
          )
          .authScrollTarget("global.login.password")

          NavigationLink(text("auth.forgotLink")) {
            GlobalForgotPasswordView(buildTrack: buildTrack) {
              viewModel.toastMessage = nil
              passwordResetMessage = text("auth.passwordUpdated")
            }
          }
          .font(.subheadline.bold())
          .foregroundStyle(Color.MeetPR.goldCTA)
          .frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)
          .padding(.bottom, MeetPRSpacing.point6)

          if let message = viewModel.toastMessage {
            GlobalAuthToast(message: message)
              .accessibilityIdentifier("global.login.toast")
              .padding(.bottom, MeetPRSpacing.space3)
          } else if let message = viewModel.blockedAccountMessage(for: session?.loginBlockReason) {
            StudentAccountNotice(
              message: message, linkTitle: text("auth.createStudentAccount"), buildTrack: buildTrack
            )
            .padding(.bottom, MeetPRSpacing.space3)
          } else if let passwordResetMessage {
            GlobalAuthToast(message: passwordResetMessage, color: Color.MeetPR.success)
              .padding(.bottom, MeetPRSpacing.space3)
          }

          GlobalAuthButton(
            title: text("auth.signIn"),
            isLoading: viewModel.isSubmitting,
            isDisabled: !viewModel.canSubmitEmail,
            isLogin: true
          ) {
            guard let session else { return }
            Task { await viewModel.signInWithEmail(using: session) }
          }
          .accessibilityIdentifier("global.login.submit")

          AuthConsentRow(hasAgreed: $viewModel.hasAgreed, buildTrack: buildTrack)
            .disabled(viewModel.isSubmitting)
            .padding(.top, MeetPRSpacing.point5)
        }

        if buildTrack == .global {
          VStack(spacing: MeetPRSpacing.point14) {
            HStack(spacing: MeetPRSpacing.space3) {
              Rectangle().fill(Color.MeetPR.borderSubtle).frame(height: MeetPRSpacing.point1)
              Text(text("auth.or"))
                .font(.MeetPR.mono(size: MeetPRFontMetrics.size12))
                .foregroundStyle(Color.MeetPR.textMuted)
              Rectangle().fill(Color.MeetPR.borderSubtle).frame(height: MeetPRSpacing.point1)
            }

            appleButton

            Button {
              guard let session else { return }
              Task { await viewModel.signInWithGoogle(using: session) }
            } label: {
              Label(text("auth.google"), systemImage: "globe")
                .font(.MeetPR.body(size: MeetPRFontMetrics.size16, weight: .bold))
                .foregroundStyle(Color.MeetPR.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: MeetPRSpacing.point52)
                .background(Color.MeetPR.surfaceCard)
                .clipShape(.rect(cornerRadius: MeetPRRadius.point14))
                .overlay {
                  RoundedRectangle(cornerRadius: MeetPRRadius.point14)
                    .stroke(Color.MeetPR.borderSubtle, lineWidth: MeetPRSpacing.point1)
                }
            }
            .disabled(viewModel.isSubmitting)
            .accessibilityIdentifier("global.login.google")
          }
        }

        Spacer(minLength: MeetPRSpacing.space6)
        NavigationLink {
          GlobalRegisterView(buildTrack: buildTrack)
        } label: {
          HStack(spacing: MeetPRSpacing.space1) {
            Text(text("auth.noAccount")).foregroundStyle(Color.MeetPR.textSecondary)
            Text(text("auth.signUp")).bold().foregroundStyle(Color.MeetPR.goldCTA)
          }
          .font(.subheadline)
          .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.minimumHitTarget)
        }
      }
      .padding(.horizontal, MeetPRSpacing.space6)
      .padding(.top, MeetPRSpacing.point26)
      .frame(maxWidth: 520, alignment: .leading)
    }
    .background { GlobalAuthBackground() }
    .hideNavigationBar()
    .onChange(of: viewModel.email) { session?.clearLoginBlockReason() }
    .onChange(of: viewModel.password) { session?.clearLoginBlockReason() }
    .onChange(of: viewModel.isSubmitting) {
      if viewModel.isSubmitting { passwordResetMessage = nil }
    }
    .task(id: viewModel.hasAgreed) {
      guard buildTrack == .global, viewModel.hasAgreed, let session else { return }
      await viewModel.prepareApple(using: session)
    }
  }

  private var appleButton: some View {
    SignInWithAppleButton(.continue) { request in
      request.requestedScopes = [.email]
      request.nonce = viewModel.appleNonceHash
    } onCompletion: { result in
      switch result {
      case .success(let authorization):
        guard let session else { return }
        guard
          let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
          let identityTokenData = credential.identityToken,
          let identityToken = String(data: identityTokenData, encoding: .utf8)
        else {
          viewModel.toastMessage = text("auth.invalidIdentityToken")
          return
        }
        let authorizationCode = credential.authorizationCode.flatMap {
          String(data: $0, encoding: .utf8)
        }
        Task {
          await viewModel.signInWithApple(
            identityToken: identityToken,
            authorizationCode: authorizationCode,
            using: session
          )
        }
      case .failure(let error):
        if let authorizationError = error as? ASAuthorizationError,
          authorizationError.code == .canceled
        {
          viewModel.toastMessage = nil
        } else {
          viewModel.toastMessage = GlobalAuthErrorMessage.message(for: error)
        }
      }
    }
    .signInWithAppleButtonStyle(colorScheme == .dark ? .black : .whiteOutline)
    .frame(maxWidth: .infinity)
    .frame(height: MeetPRSpacing.point52)
    .clipShape(.rect(cornerRadius: MeetPRRadius.point14))
    .overlay {
      RoundedRectangle(cornerRadius: MeetPRRadius.point14)
        .stroke(Color.MeetPR.borderSubtle, lineWidth: MeetPRSpacing.point1)
    }
    .disabled(!viewModel.hasAgreed || viewModel.appleNonceHash == nil || viewModel.isSubmitting)
    .allowsHitTesting(viewModel.hasAgreed)
    .accessibilityHidden(!viewModel.hasAgreed)
    .overlay {
      if !viewModel.hasAgreed {
        Button {
          viewModel.requireConsent()
        } label: {
          Color.clear.contentShape(.rect)
        }
        .accessibilityLabel(text("auth.apple"))
      }
    }
    .accessibilityIdentifier("global.login.apple")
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

@available(iOS 17.0, macOS 14.0, *)
private struct StudentAccountNotice: View {
  let message: String
  let linkTitle: String
  let buildTrack: MeetPRBuildTrack

  var body: some View {
    let explanation = Text(message)
      .font(Font.MeetPR.footnote)
      .foregroundStyle(Color.MeetPR.danger)
    let register = NavigationLink(linkTitle) { GlobalRegisterView(buildTrack: buildTrack) }
      .font(.MeetPR.body(size: MeetPRFontMetrics.size13, weight: .semibold))
      .foregroundStyle(Color.MeetPR.goldText)

    ViewThatFits(in: .horizontal) {
      HStack(alignment: .firstTextBaseline, spacing: MeetPRSpacing.space1) {
        explanation
        register
      }
      .fixedSize()
      VStack(alignment: .leading, spacing: MeetPRSpacing.space1) {
        explanation
        register
      }
    }
  }
}

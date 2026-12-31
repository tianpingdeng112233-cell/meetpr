import DesignSystem
import SwiftUI

@available(iOS 17.0, macOS 14.0, *)
struct SignupCodeField: View {
  @Bindable var viewModel: GlobalRegisterViewModel
  let onSendCode: () async -> Void
  let onSignIn: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.space2) {
      PhoneCodeField(
        title: text("auth.signupCode"), code: $viewModel.code,
        remaining: viewModel.cooldownRemaining, sent: viewModel.sentEmail != nil,
        canSend: viewModel.canSendCode, sending: viewModel.isSendingCode,
        invalid: viewModel.codeError != nil, signupEmail: true, tick: viewModel.tickCooldown,
        send: onSendCode)
      if let error = viewModel.codeError {
        Text(error)
          .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
          .foregroundStyle(Color.MeetPR.danger)
          .accessibilityIdentifier("china.register.codeError")
      }
      if let sentEmail = viewModel.sentEmail, viewModel.codeError == nil {
        Text(text("auth.signupSent").replacing("{email}", with: sentEmail))
          .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
          .foregroundStyle(Color.MeetPR.textSecondary)
      }
      if viewModel.sentEmail != nil {
        Text(helpText)
          .accessibilityIdentifier("china.register.signInHelp")
          .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
          .foregroundStyle(Color.MeetPR.textMuted)
          .environment(
            \.openURL,
            OpenURLAction { _ in
              onSignIn()
              return .handled
            })
      }
    }
  }

  private func text(_ key: String) -> String {
    EmailAuthStrings.text(key, track: .china)
  }

  private var helpText: AttributedString {
    var action = AttributedString(text("auth.signupHelpAction"))
    action[AttributeScopes.FoundationAttributes.LinkAttribute.self] = URL(
      string: "meetpr://sign-in")
    return AttributedString(text("auth.signupHelpPrefix")) + action
      + AttributedString(text("auth.signupHelpSuffix"))
  }
}

import DesignSystem
import SwiftUI

@available(iOS 17.0, macOS 14.0, *)
struct ChangePasswordSheet: View {
  @Bindable var viewModel: ChangePasswordViewModel
  let onSaved: () -> Void
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Form {
        Section {
          SecureField(
            StudentStrings.localized(.accountSecuritySheets014), text: $viewModel.oldPassword
          )
          .accessibilityIdentifier("account.password.old")
          SecureField(
            StudentStrings.localized(.accountSecuritySheets015), text: $viewModel.newPassword
          )
          .accessibilityIdentifier("account.password.new")
          SecureField(
            StudentStrings.localized(.accountSecuritySheets016), text: $viewModel.confirmPassword
          )
          .accessibilityIdentifier("account.password.confirm")
        } footer: {
          if let message = viewModel.localValidationMessage {
            Text(message).foregroundStyle(Color.MeetPR.dangerMuted)
          } else {
            Text(StudentStrings.localized(.accountSecuritySheets017))
          }
        }

        if case .failed(let message) = viewModel.state {
          Label(message, systemImage: "exclamationmark.triangle")
            .foregroundStyle(Color.MeetPR.dangerMuted)
        }

        GoldCTA(
          viewModel.state == .submitting
            ? StudentStrings.localized(.accountSecuritySheets018)
            : StudentStrings.localized(.accountSecuritySheets019),
          sub: nil,
          icon: .none,
          isDisabled: !viewModel.canSubmit,
          isLoading: viewModel.state == .submitting
        ) {
          Task {
            await viewModel.submit()
            if viewModel.state == .saved {
              onSaved()
            }
          }
        }
        .accessibilityIdentifier("account.password.submit")
      }
      .scrollContentBackground(.hidden)
      .background(Color.MeetPR.bgBase)
      .navigationTitle(StudentStrings.localized(.accountSecuritySheets001))
      #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(StudentStrings.localized(.accountSecuritySheets013)) { dismiss() }
            .disabled(viewModel.state == .submitting)
        }
      }
    }
  }
}

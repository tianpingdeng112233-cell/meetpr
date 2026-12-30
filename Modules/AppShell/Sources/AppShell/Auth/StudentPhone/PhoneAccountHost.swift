import Combine
import CoreModels
import DesignSystem
import Networking
import StudentKit
import SwiftUI

struct PhoneAccountHost: ViewModifier {
  let user: User
  @Environment(Session.self) private var session
  @Environment(\.isStudentPresentationBlocked) private var blocked
  @State private var account = PhoneAccount()
  @State private var keyboard = false
  @Environment(\.scenePhase) private var phase

  func body(content: Content) -> some View {
    if BuildConfig.buildTrack == .china {
      content
        .environment(account)
        .environment(\.isStudentPresentationBlocked, blocked || account.dialog != nil || keyboard)
        .allowsHitTesting(account.dialog == nil)
        .accessibilityHidden(account.dialog != nil)
        .overlay {
          if let dialog = account.dialog {
            PhoneAccountDialog(dialog: dialog, account: account) {
              if dialog == .bind { account.toast = phoneText("linked") }
            }
          }
        }
        .overlay(alignment: .bottom) {
          if let message = account.toast {
            Text(message).font(.subheadline.bold())
              .padding().background(.regularMaterial, in: .capsule).padding()
              // Clear the tab bar, which this overlay sits above.
              .padding(.bottom, MeetPRSpacing.minimumHitTarget + MeetPRSpacing.space4)
              .allowsHitTesting(false)
              .task(id: message) {
                do { try await ContinuousClock().sleep(for: .seconds(2)) } catch { return }
                account.toast = nil
              }
          }
        }
        #if os(iOS)
          .onReceive(
            NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)
          ) { _ in
            keyboard = true
          }
          .onReceive(
            NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)
          ) { _ in
            keyboard = false
          }
        #endif
        .onChange(of: user, initial: true) { _, value in
          if account.status == .ready { account.apply(value) }
        }
        .task { await account.monitorConnectivity() }
        .onChange(of: phase) { _, newPhase in
          if newPhase == .active { Task { await account.retryIfNeeded() } }
        }
        .task(id: session.phoneFeature.resolved) {
          await session.preparePhoneAccount(account)
        }
    } else {
      content
    }
  }

}

private struct PhoneAccountDialog: View {
  let dialog: PhoneAccount.Dialog
  let account: PhoneAccount
  let completed: () -> Void
  @State private var model: StudentPhoneModel
  @State private var feedback = false
  @Environment(Session.self) private var session
  @Environment(\.dynamicTypeSize) private var size

  init(dialog: PhoneAccount.Dialog, account: PhoneAccount, completed: @escaping () -> Void) {
    self.dialog = dialog
    self.account = account
    self.completed = completed
    let mode: StudentPhoneModel.Mode =
      switch dialog {
      case .bind: .bind
      case .change: .change
      case .setPassword: .setPassword
      }
    _model = State(
      initialValue: StudentPhoneModel(mode, hasPassword: account.hasPassword, profile: account))
  }

  private var title: String {
    switch dialog {
    case .bind: phoneText("linkPhone")
    case .change: phoneText("changePhone")
    case .setPassword: phoneText("setPassword")
    }
  }

  var body: some View {
    let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
    ZStack(alignment: dialog == .bind ? .center : .bottom) {
      Color.black.opacity(0.48).ignoresSafeArea()
      VStack(spacing: MeetPRSpacing.space4) {
        ViewThatFits(in: .vertical) {
          PhoneAccountInputs(model: model, title: title, old: account.masked, feedback: $feedback)
            .fixedSize(horizontal: false, vertical: true)
          ScrollView {
            PhoneAccountInputs(model: model, title: title, old: account.masked, feedback: $feedback)
          }.scrollDismissesKeyboard(.interactively)
        }
        layout {
          GoldCTA(
            phoneText(dialog == .bind ? "later" : "cancel"),
            sub: nil, variant: .secondary, icon: .none, isDisabled: model.submitting
          ) {
            account.dialog = nil
          }
          GoldCTA(
            phoneText(dialog == .bind ? "link" : dialog == .change ? "change" : "save"),
            sub: nil, variant: .primary, icon: .none,
            isDisabled: !model.canSubmit, isLoading: model.submitting
          ) {
            Task {
              if await model.submit(using: session) {
                completed()
                account.dialog = nil
              }
            }
          }
        }
        .fixedSize(horizontal: false, vertical: true)
      }
      .foregroundStyle(Color.MeetPR.textPrimary)
      .padding(MeetPRSpacing.space4)
      .frame(maxWidth: dialog == .bind ? 360 : 520)
      .background {
        if dialog == .bind {
          Color.MeetPR.surfaceCard.clipShape(.rect(cornerRadius: MeetPRRadius.card))
        } else {
          Color.MeetPR.surfaceCard.clipShape(
            .rect(topLeadingRadius: MeetPRRadius.card, topTrailingRadius: MeetPRRadius.card)
          )
          .ignoresSafeArea(.container, edges: .bottom)
        }
      }
      .padding(dialog == .bind ? MeetPRSpacing.space6 : 0)
      .accessibilityAddTraits(.isModal)
    }
    .sheet(isPresented: $feedback) { PhoneSupport() }
  }
}

private struct PhoneAccountInputs: View {
  @Bindable var model: StudentPhoneModel
  let title: String
  let old: String?
  @Binding var feedback: Bool
  @Environment(Session.self) private var session

  var body: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.space3) {
      Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
      if model.mode == .bind {
        Text(phoneText("linkHint")).font(.subheadline).foregroundStyle(Color.MeetPR.textSecondary)
      } else if model.mode == .setPassword {
        AuthSecureField(
          phoneText("newPassword"), text: $model.password,
          placeholder: phoneText("shortPassword"), usesEmailTypography: true)
        AuthSecureField(
          phoneText("confirmPassword"), text: $model.confirmation,
          placeholder: phoneText("confirmPlaceholder"),
          errorMessage: model.confirmation.isEmpty || model.confirmation == model.password
            ? nil : phoneText("passwordMismatch"), usesEmailTypography: true)
        PhoneIssue(model: model) { _ in }
      } else if let current = model.current {
        @Bindable var current = current
        PhoneCodeField(
          title: phoneText("oldPhone") + " " + (old ?? ""), code: $current.code,
          remaining: current.remaining, sent: current.sent, canSend: current.canSend,
          sending: current.sending, invalid: current.error != nil, tick: current.tick
        ) { await current.send(using: session) }
        PhoneIssue(model: current) { _ in }
      } else {
        AuthSecureField(
          phoneText("loginPassword"), text: $model.password,
          placeholder: phoneText("loginPasswordPlaceholder"),
          errorMessage: model.passwordError, usesEmailTypography: true)
      }
      if model.mode != .setPassword {
        StudentPhoneFields(model: model) { _ in feedback = true }
      }
    }
    .disabled(model.submitting)
  }
}

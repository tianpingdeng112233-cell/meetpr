import Combine
import DesignSystem
import SwiftUI

struct PhoneSegments: View {
  @Binding var phone: Bool
  var register = false
  @Environment(\.colorScheme) private var scheme
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
    layout {
      ForEach([true, false], id: \.self) { first in
        let key =
          register
          ? (first ? "phoneSignup" : "emailSignup")
          : (first ? "codeLogin" : "passwordLogin")
        Button {
          phone = first
        } label: {
          Text(phoneText(key)).font(.subheadline.bold())
            .foregroundStyle(first == phone ? Color.MeetPR.goldText : Color.MeetPR.textMuted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.minimumHitTarget)
            .background {
              if first == phone {
                Color.MeetPR.surfaceCard
                  .overlay(Color.MeetPR.goldSoft.opacity(scheme == .dark ? 0.75 : 0))
                  .clipShape(.rect(cornerRadius: MeetPRRadius.point14))
              }
            }
        }
        .accessibilityAddTraits(first == phone ? .isSelected : [])
      }
    }
    .padding(MeetPRSpacing.space1)
    .background {
      Color.MeetPR.surfaceCard
        .overlay(Color.MeetPR.goldSoft.opacity(scheme == .dark ? 1 : 0.8))
        .clipShape(.rect(cornerRadius: MeetPRRadius.card))
    }
  }
}

struct StudentPhoneFields: View {
  @Bindable var model: StudentPhoneModel
  @Environment(Session.self) private var session
  var action: (String) -> Void
  @FocusState private var focused: Bool

  var body: some View {
    let login = model.mode == .login
    VStack(alignment: .leading, spacing: login ? MeetPRSpacing.point18 : MeetPRSpacing.point14) {
      if model.mode == .reset {
        GlobalEmailField(
          phoneText("account"), text: $model.account, placeholder: phoneText("accountPlaceholder"),
          usesEmailTypography: true, invalid: model.invalidRecipient
        )
        .authScrollTarget("global.forgot.email")
      } else {
        let title = phoneText(model.mode == .change ? "newPhone" : "phone")
        VStack(alignment: .leading, spacing: login ? MeetPRSpacing.space4 : MeetPRSpacing.space2) {
          Text(title).font(LoginFieldFont.label)
            .foregroundStyle(Color.MeetPR.textMuted)
          HStack {
            Text("+86").foregroundStyle(Color.MeetPR.textSecondary)
            Divider().frame(height: MeetPRSpacing.space4)
            TextField("", text: $model.account, prompt: phonePrompt("phoneHint"))
              .textFieldStyle(.plain)
              .focused($focused)
              #if os(iOS)
                .keyboardType(.numberPad)
                .textContentType(.telephoneNumber)
              #endif
              .accessibilityLabel(title + " +86")
              .onChange(of: model.account) { _, value in
                let digits = GlobalAuthValidation.asciiDigits(from: value)
                let national =
                  digits.count == 13 && digits.hasPrefix("86")
                  ? String(digits.dropFirst(2)) : digits
                model.account = String(national.prefix(11))
              }
          }
          .font(LoginFieldFont.input)
          .frame(minHeight: login ? nil : MeetPRSpacing.minimumHitTarget)
        }
        .phoneFieldStyle(
          invalid: model.invalidRecipient, focused: focused, login: login
        )
        .authScrollTarget("china.phone")
      }

      if model.mode != .login && model.conflict != nil {
        PhoneIssue(model: model, action: action)
      }
      PhoneCodeField(
        title: phoneText("signupCode"), code: $model.code, remaining: model.remaining,
        sent: model.sent, canSend: model.canSend, sending: model.sending,
        invalid: model.invalidCode, login: login, tick: model.tick
      ) { await model.send(using: session) }
      .authScrollTarget("china.code")

      if model.mode == .login || model.conflict == nil {
        PhoneIssue(model: model, action: action)
      }
    }
    .disabled(model.submitting)
  }
}

struct PhoneIssue: View {
  let model: StudentPhoneModel
  let action: (String) -> Void

  var body: some View {
    if let error = model.error {
      let content = PhoneIssueContent(model: model, action: action)
      ViewThatFits(in: .horizontal) {
        HStack { content }.fixedSize()
        VStack(alignment: .leading) { content }
      }
      .onChange(of: error, initial: true) {
        AccessibilityNotification.Announcement(error).post()
      }
    }
  }

}

private struct PhoneIssueContent: View {
  let model: StudentPhoneModel
  let action: (String) -> Void

  var body: some View {
    Text(model.error ?? "").font(.footnote).foregroundStyle(Color.MeetPR.danger)
      .fixedSize(horizontal: false, vertical: true)
    if let conflict = model.conflict {
      let key =
        conflict == .studentNotFound
        ? "goRegister"
        : model.mode == .register ? "goSignIn" : "support"
      Button(phoneText(key)) { action(model.account) }
        .font(.footnote.bold()).foregroundStyle(Color.MeetPR.goldText)
        .padding(.horizontal, MeetPRSpacing.space3)
        .padding(.vertical, MeetPRSpacing.space2)
        .background(Color.MeetPR.gold500.opacity(0.14), in: .capsule)
        .frame(minHeight: MeetPRSpacing.minimumHitTarget)
    }
  }
}

struct PhoneCodeField: View {
  let title: String
  @Binding var code: String
  let remaining: Int
  let sent: Bool
  let canSend: Bool
  let sending: Bool
  let invalid: Bool
  var login = false
  var signupEmail = false
  var tick: () -> Void = {}
  let send: () async -> Void
  @FocusState private var focused: Bool
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
    let label = Text(title).font(LoginFieldFont.label)
      .foregroundStyle(Color.MeetPR.textMuted)
    let input = TextField("", text: $code, prompt: phonePrompt("codePlaceholder"))
      .textFieldStyle(.plain).font(LoginFieldFont.input)
      .focused($focused)
      .accessibilityLabel(title)
      .accessibilityIdentifier(signupEmail ? "china.register.code" : "phone.code")
      #if os(iOS)
        .keyboardType(.numberPad)
        .textContentType(.oneTimeCode)
      #endif
      .onChange(of: code) { _, value in
        code = String(GlobalAuthValidation.asciiDigits(from: value).prefix(6))
      }
    let action = Button {
      Task { await send() }
    } label: {
      if sending {
        ProgressView()
      } else {
        Text(
          remaining > 0
            ? phoneText("resendCountdown").replacing("{n}", with: String(remaining))
            : phoneText(sent ? "resend" : "getCode")
        )
        .font(.subheadline.bold()).fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(canSend ? Color.MeetPR.goldText : Color.MeetPR.textMuted)
      }
    }
    .frame(minHeight: MeetPRSpacing.minimumHitTarget)
    .padding(.horizontal, MeetPRSpacing.space2)
    .background(
      canSend ? Color.MeetPR.gold500.opacity(0.14) : Color.MeetPR.surfaceRaised,
      in: .rect(cornerRadius: MeetPRRadius.point14)
    )
    .layoutPriority(1)
    .disabled(!canSend)
    .accessibilityIdentifier(signupEmail ? "china.register.sendCode" : "phone.send")
    Group {
      if login && !size.isAccessibilitySize {
        HStack {
          VStack(alignment: .leading, spacing: MeetPRSpacing.space4) {
            label
            input
          }
          action.offset(y: MeetPRSpacing.space4)
        }
      } else {
        VStack(alignment: .leading, spacing: MeetPRSpacing.space1) {
          label
          layout {
            input
            action
          }
        }
      }
    }
    .phoneFieldStyle(invalid: invalid, focused: focused, login: login)
    .onAppear(perform: tick)
    .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
      if remaining > 0 { tick() }
    }
  }
}

private enum LoginFieldFont {
  static let label = Font.MeetPR.body(size: MeetPRFontMetrics.size12, weight: .semibold)
  static let input = Font.MeetPR.body(size: MeetPRFontMetrics.size16, weight: .semibold)
}

private func phonePrompt(_ key: String) -> Text {
  Text(phoneText(key)).foregroundStyle(Color.MeetPR.textDisabled)
}

extension View {
  fileprivate func phoneFieldStyle(invalid: Bool, focused: Bool, login: Bool) -> some View {
    let border =
      invalid ? Color.MeetPR.danger : focused ? Color.MeetPR.gold500 : Color.MeetPR.borderSubtle
    return padding(.horizontal, login ? MeetPRSpacing.space4 : MeetPRSpacing.point14)
      .padding(.vertical, login ? MeetPRSpacing.space3 : MeetPRSpacing.point14)
      .frame(maxWidth: .infinity, minHeight: login ? 96 : nil, alignment: .leading)
      .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: MeetPRRadius.point14))
      .overlay {
        RoundedRectangle(cornerRadius: MeetPRRadius.point14).stroke(border, lineWidth: 1)
      }
  }
}

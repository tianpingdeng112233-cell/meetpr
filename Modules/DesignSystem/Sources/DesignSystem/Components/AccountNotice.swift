import SwiftUI

extension View {
  /// Presents the account notice above navigation and any settings scroll view.
  public func accountNotice(
    isPresented: Binding<Bool>, title: String, message: String, confirm: String,
    cancel: String? = nil, onConfirm: @escaping () -> Void = {}
  ) -> some View {
    modifier(
      AccountNoticePresentation(
        isPresented: isPresented, title: title, message: message,
        confirm: confirm, cancel: cancel, onConfirm: onConfirm))
  }

  public func accountNotice<Notice: View>(
    isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
    @ViewBuilder notice: @escaping () -> Notice
  ) -> some View {
    #if os(iOS)
      fullScreenCover(isPresented: isPresented, onDismiss: onDismiss) {
        notice().meetPRStudentAppearance().presentationBackground(.clear)
      }
    #else
      sheet(isPresented: isPresented, onDismiss: onDismiss) { notice().meetPRStudentAppearance() }
    #endif
  }
}

private struct AccountNoticePresentation: ViewModifier {
  @Binding var isPresented: Bool
  let title: String
  let message: String
  let confirm: String
  let cancel: String?
  let onConfirm: () -> Void
  @State private var confirmed = false

  func body(content: Content) -> some View {
    content.accountNotice(isPresented: $isPresented, onDismiss: finish) {
      AccountNotice(
        title: title, message: message, confirm: confirm, cancel: cancel,
        confirmRole: cancel == nil ? nil : .destructive
      ) { didConfirm in
        confirmed = didConfirm
        isPresented = false
      }
    }
  }

  private func finish() {
    if confirmed {
      confirmed = false
      onConfirm()
    }
  }
}

public struct AccountNotice: View {
  let title: String
  let message: Text
  let confirm: String
  let cancel: String?
  let confirmRole: ButtonRole?
  let dismiss: (Bool) -> Void
  @Environment(\.colorScheme) private var scheme

  public init(
    title: String, message: String, confirm: String, cancel: String?,
    confirmRole: ButtonRole? = nil,
    dismiss: @escaping (Bool) -> Void
  ) {
    self.init(
      title: title, message: Text(message), confirm: confirm, cancel: cancel,
      confirmRole: confirmRole, dismiss: dismiss)
  }

  public init(
    title: String, message: Text, confirm: String, cancel: String?,
    confirmRole: ButtonRole? = nil,
    dismiss: @escaping (Bool) -> Void
  ) {
    self.title = title
    self.message = message
    self.confirm = confirm
    self.cancel = cancel
    self.confirmRole = confirmRole
    self.dismiss = dismiss
  }

  public var body: some View {
    ZStack {
      (scheme == .dark
        ? Color.black.opacity(0.6) : Color(red: 0.067, green: 0.094, blue: 0.153).opacity(0.45))
        .ignoresSafeArea()
      VStack(alignment: .leading, spacing: MeetPRSpacing.space2) {
        Text(title).font(.headline).accessibilityAddTraits(.isHeader)
        message.font(.subheadline).foregroundStyle(Color.MeetPR.textSecondary)
        HStack(spacing: MeetPRSpacing.point10) {
          if let cancel {
            action(cancel, primary: false, color: Color.MeetPR.textPrimary) { dismiss(false) }
          }
          action(
            confirm, primary: confirmRole != .destructive,
            color: confirmRole == .destructive ? Color.MeetPR.dangerMuted : Color.MeetPR.bgBase
          ) {
            dismiss(true)
          }
        }
        .padding(.top, MeetPRSpacing.point10)
      }
      .padding(.horizontal, MeetPRSpacing.space5)
      .padding(.top, MeetPRSpacing.point22)
      .padding(.bottom, MeetPRSpacing.space4)
      .frame(maxWidth: 340, alignment: .leading)
      .foregroundStyle(Color.MeetPR.textPrimary)
      .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 22))
      .padding(.horizontal, MeetPRSpacing.point32)
    }
    .accessibilityAddTraits(.isModal)
    .interactiveDismissDisabled()
  }

  private func action(_ label: String, primary: Bool, color: Color, perform: @escaping () -> Void)
    -> some View
  {
    Button(action: perform) {
      Text(label).font(.headline)
        .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.point48)
        .foregroundStyle(color)
        .background(primary ? Color.MeetPR.textPrimary : Color.MeetPR.surfaceCard, in: .capsule)
        .overlay { Capsule().strokeBorder(primary ? Color.clear : Color.MeetPR.borderDefault) }
    }.buttonStyle(.plain)
  }
}

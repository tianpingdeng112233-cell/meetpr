import CoreModels
import DesignSystem
import SwiftUI

extension EnvironmentValues {
  @Entry var skipCoach: String?
}

struct DaySkipControls: View {
  let model: TodayWorkoutViewModel
  let action: DaySkipAction
  let coach: String

  var body: some View {
    HStack(spacing: MeetPRSpacing.space2) {
      if action == .request {
        TrainingAddButton(
          title: .skipRequest, showsPlus: false, skipAction: action,
          action: model.beginDaySkip)
      } else {
        let approved = action == .restore
        let text =
          approved
          ? StudentStrings.localized(.skipApproved)
          : StudentStrings.replacing(.skipPending, values: [coach])
        Label(text, systemImage: approved ? "forward.end" : "clock")
          .font(.MeetPR.body(size: 13, weight: .semibold))
          .foregroundStyle(approved ? Color.MeetPR.textSecondary : Color.MeetPR.goldText)
          .padding(.horizontal, 11).padding(.vertical, 5)
          .frame(minHeight: 28)
          .background(approved ? Color.MeetPR.bgStack : Color.MeetPR.goldSoft, in: .capsule)
          .contextMenu {
            if model.isSkipDemo && !approved {
              Button(StudentStrings.localized(.skipDemoApprove)) {
                Task { await model.demoDecision(.approved) }
              }
              Button(StudentStrings.localized(.skipDemoDecline)) {
                Task { await model.demoDecision(.declined) }
              }
            }
          }
        TrainingAddButton(
          title: approved ? .skipRestore : .skipWithdraw, showsPlus: false, skipAction: action
        ) {
          Task { await model.removeDaySkip() }
        }
        .fixedSize()
      }
    }
    .disabled(model.skipSession.busy)
  }
}

struct DaySkipPresentation: ViewModifier {
  let model: TodayWorkoutViewModel
  let coach: String?
  let onDismiss: () -> Void

  func body(content: Content) -> some View {
    @Bindable var session = model.skipSession
    content
      .environment(\.skipCoach, coach)
      #if os(iOS)
        .fullScreenCover(item: $session.draft, onDismiss: onDismiss) { draft in
          DaySkipDialog(session: session, date: draft.day.date) {
            if let coach { Task { await model.submitDaySkip(coach: coach) } }
          }
          .presentationBackground(.clear)
        }
      #else
        .sheet(item: $session.draft, onDismiss: onDismiss) { draft in
          DaySkipDialog(session: session, date: draft.day.date) {
            if let coach { Task { await model.submitDaySkip(coach: coach) } }
          }
        }
      #endif
  }
}

private struct DaySkipDialog: View {
  @Bindable var session: DaySkipSession
  let date: Date
  let send: () -> Void
  @FocusState private var focused: Bool

  var body: some View {
    ZStack {
      Button {
        if session.reason.isEmpty { session.cancel() }
      } label: {
        Color.black.opacity(0.38).ignoresSafeArea()
      }
      .buttonStyle(.plain)
      .accessibilityHidden(true)
      VStack(spacing: 14) {
        ViewThatFits(in: .vertical) {
          DaySkipFields(session: session, date: date, focused: $focused)
            .fixedSize(horizontal: false, vertical: true)
          ScrollView { DaySkipFields(session: session, date: date, focused: $focused) }
        }
        HStack(spacing: 10) {
          FinishOption(text: .addedCancel, action: session.cancel)
          Button(action: send) {
            Text(StudentStrings.localized(.skipSend))
              .fixedSize(horizontal: false, vertical: true)
              .multilineTextAlignment(.center)
              .padding(MeetPRSpacing.space2)
              .frame(maxWidth: .infinity, minHeight: 50)
              .foregroundStyle(
                session.canSend ? Color.MeetPR.inkOnCTAFill : Color.MeetPR.textMuted
              )
              .background(
                session.canSend ? Color.MeetPR.gold500 : Color.MeetPR.bgStack, in: .capsule
              )
              .contentShape(.capsule)
          }
          .disabled(!session.canSend)
        }
        .font(.headline)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .buttonStyle(PressScaleButtonStyle(dimsWhenDisabled: false))
        .layoutPriority(1)
      }
      .disabled(session.busy)
      .padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 16)
      .frame(maxWidth: 420)
      .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 26))
      .padding(16)
      .foregroundStyle(Color.MeetPR.textPrimary)
    }
    .interactiveDismissDisabled(session.busy || !session.reason.isEmpty)
    .accessibilityAddTraits(.isModal)
    .accessibilityAction(.escape) { session.cancel() }
    .task { focused = true }
  }
}

private struct DaySkipFields: View {
  @Bindable var session: DaySkipSession
  let date: Date
  let focused: FocusState<Bool>.Binding
  @Environment(\.locale) private var locale

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .firstTextBaseline) {
        Text(StudentStrings.localized(.skipRequest)).font(.headline)
        Text(WeekDateText.label(date, locale: locale)).font(.body)
          .foregroundStyle(Color.MeetPR.textMuted)
      }
      TextField(StudentStrings.localized(.skipReason), text: $session.reason, axis: .vertical)
        .focused(focused)
        .lineLimit(1...4)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(minHeight: 104, alignment: .topLeading)
        .overlay {
          RoundedRectangle(cornerRadius: 14).strokeBorder(Color.MeetPR.gold500, lineWidth: 1.5)
        }
      if let failure = session.failure {
        Text(failure).foregroundStyle(Color.MeetPR.danger)
      }
    }
  }
}

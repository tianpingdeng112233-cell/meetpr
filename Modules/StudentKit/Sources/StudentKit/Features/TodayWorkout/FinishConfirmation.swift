import DesignSystem
import SwiftUI

struct FinishConfirmation: View {
  let model: TodayWorkoutViewModel
  @State private var skipReminder = false
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    ZStack {
      Color.black.opacity(0.42).ignoresSafeArea()
      if let progress = model.finishConfirmation {
        VStack(alignment: .leading, spacing: MeetPRSpacing.space4) {
          let count = [String(progress.remaining)]
          VStack(alignment: .leading, spacing: MeetPRSpacing.space2) {
            Text(
              progress.done == 0
                ? StudentStrings.localized(.finishNone)
                : StudentStrings.replacing(.finishMissing, values: count)
            )
            .font(.headline)
            Text(
              progress.done == 0
                ? StudentStrings.replacing(.finishAll, values: count)
                : StudentStrings.localized(.finishRemaining)
            )
            .font(.subheadline)
            .foregroundStyle(Color.MeetPR.textSecondary)
          }
          Toggle(isOn: $skipReminder) {
            Text(StudentStrings.localized(.finishSkip))
          }
          .toggleStyle(ReminderCheckbox())
          let layout =
            size.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
          layout {
            Button(action: model.cancelFinish) {
              Text(StudentStrings.localized(.finishCancel))
                .frame(maxWidth: .infinity, minHeight: 50)
                .contentShape(.capsule)
                .overlay { Capsule().strokeBorder(Color.MeetPR.borderStrong) }
            }
            Button {
              Task { await model.confirmFinish(skipReminder: skipReminder) }
            } label: {
              Text(StudentStrings.localized(.finishConfirm))
                .frame(maxWidth: .infinity, minHeight: 50)
                .foregroundStyle(Color.MeetPR.ctaText)
                .background(Color.MeetPR.ctaBackground, in: .capsule)
            }
          }
          .font(.body.bold())
          .buttonStyle(PressScaleButtonStyle())
        }
        .foregroundStyle(Color.MeetPR.textPrimary)
        .padding(MeetPRSpacing.space5)
        .frame(maxWidth: 340)
        .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 24))
        .padding(.horizontal, MeetPRSpacing.space4)
      }
    }
    .interactiveDismissDisabled()
    .accessibilityAddTraits(.isModal)
    .accessibilityAction(.escape) { model.cancelFinish() }
  }
}

private struct ReminderCheckbox: ToggleStyle {
  func makeBody(configuration: Configuration) -> some View {
    Button {
      configuration.isOn.toggle()
    } label: {
      HStack {
        Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
          .font(.title2)
        configuration.label.font(.subheadline)
      }
      .foregroundStyle(Color.MeetPR.textSecondary)
      .frame(minHeight: MeetPRSpacing.minimumHitTarget)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityRepresentation {
      Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
    }
  }
}

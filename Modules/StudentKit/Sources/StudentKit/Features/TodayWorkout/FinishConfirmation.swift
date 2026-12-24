import DesignSystem
import SwiftUI

/// Keep the background blocked until the card and scrim have both faded out.
@MainActor
@Observable
final class FinishConfirmationPresentation {
  private(set) var model: TodayWorkoutViewModel?
  private(set) var progress: TrainingSetProgress?

  func update(for workout: TodayWorkoutViewModel, reduceMotion: Bool) {
    let animation: Animation? = reduceMotion ? nil : .easeInOut(duration: 0.2)
    if let current = workout.finishConfirmation {
      withAnimation(animation) {
        model = workout
        progress = current
      }
    } else if model === workout {
      if reduceMotion {
        progress = nil
        model = nil
        return
      }
      withAnimation(animation, completionCriteria: .removed) {
        progress = nil
      } completion: {
        if self.progress == nil { self.model = nil }
      }
    }
  }
}

struct FinishConfirmationHost: ViewModifier {
  let presentation: FinishConfirmationPresentation

  func body(content: Content) -> some View {
    content
      .allowsHitTesting(presentation.model == nil)
      .accessibilityHidden(presentation.model != nil)
      .overlay {
        if let model = presentation.model, let progress = presentation.progress {
          FinishConfirmation(model: model, progress: progress)
            .transition(.opacity)
        }
      }
  }
}

struct FinishConfirmation: View {
  let model: TodayWorkoutViewModel
  let progress: TrainingSetProgress
  @State private var skipReminder = false
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    ZStack {
      Color.black.opacity(0.42).ignoresSafeArea()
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

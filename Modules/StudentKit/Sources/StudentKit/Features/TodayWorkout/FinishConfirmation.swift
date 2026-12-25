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

  var body: some View {
    ZStack {
      Color.black.opacity(0.42).ignoresSafeArea()
      ViewThatFits(in: .vertical) {
        card().fixedSize(horizontal: false, vertical: true)
        ScrollView { card() }
      }
    }
    .accessibilityAddTraits(.isModal)
    .accessibilityAction(.escape) { model.cancelFinish() }
  }

  private func confirm() {
    Task { await model.confirmFinish(skipReminder: skipReminder) }
  }

  private func later() {
    Task { await model.confirmFinish(skipReminder: skipReminder, later: true) }
  }

  private func card() -> some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.space4) {
      let count = [String(progress.remaining)]
      VStack(alignment: .leading, spacing: MeetPRSpacing.space2) {
        Text(
          progress.done == 0
            ? StudentStrings.localized(.finishNone)
            : StudentStrings.replacing(.finishMissing, values: count)
        )
        .font(.headline)
        if progress.done == 0 {
          Text(StudentStrings.replacing(.finishAll, values: count))
            .font(.subheadline)
            .foregroundStyle(Color.MeetPR.textSecondary)
        }
      }
      Toggle(isOn: $skipReminder) {
        Text(StudentStrings.localized(.finishSkip))
      }
      .toggleStyle(ReminderCheckbox())
      ViewThatFits(in: .horizontal) {
        HStack(spacing: MeetPRSpacing.space2) {
          FinishOption(text: .finishCancel, action: model.cancelFinish)
          if progress.done > 0 { FinishOption(text: .finishLater, action: later) }
          FinishOption(text: .finishConfirm, primary: true, action: confirm)
        }
        VStack(spacing: MeetPRSpacing.space2) {
          FinishOption(text: .finishConfirm, primary: true, action: confirm)
          if progress.done > 0 { FinishOption(text: .finishLater, action: later) }
          FinishOption(text: .finishCancel, action: model.cancelFinish)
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

private struct FinishOption: View {
  let text: StudentStrings.Key
  var primary = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(StudentStrings.localized(text))
        .fixedSize(horizontal: false, vertical: true)
        .multilineTextAlignment(.center)
        .padding(.horizontal, MeetPRSpacing.space2)
        .padding(.vertical, MeetPRSpacing.space2)
        .frame(maxWidth: .infinity, minHeight: 50)
        .foregroundStyle(primary ? Color.MeetPR.ctaText : Color.MeetPR.textPrimary)
        .background(primary ? Color.MeetPR.ctaBackground : .clear, in: .capsule)
        .overlay {
          if !primary { Capsule().strokeBorder(Color.MeetPR.borderStrong) }
        }
        .contentShape(.capsule)
    }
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

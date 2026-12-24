import DesignSystem
import SwiftUI

extension TrainingSetProgress {
  var spoken: String {
    StudentStrings.replacing(.setResultProgress, values: [String(done), String(total)])
  }
}

struct FinishTrainingButton: View {
  let action: () -> Void
  var title = StudentStrings.localized(.finishToday)
  var progress = TrainingSetProgress([])
  var finishing = false
  var isEnabled = true
  var isLoading = false

  var body: some View {
    let counter = Text("\(finishing ? progress.total : progress.done)/\(progress.total)")
      .font(.MeetPR.body(size: MeetPRFontMetrics.size13, weight: .semibold))
      .monospacedDigit()
      .fixedSize()
    Button(action: action) {
      HStack(spacing: MeetPRSpacing.space2) {
        if progress.total > 0 {
          counter.hidden().accessibilityHidden(true)
        }
        Spacer(minLength: 0)
        if isLoading {
          ProgressView().tint(Color.MeetPR.finishText)
        } else {
          Image(systemName: "checkmark.circle")
            .font(.MeetPR.system(size: MeetPRFontMetrics.size19, weight: .semibold))
        }
        Text(title)
          .font(.MeetPR.body(size: MeetPRFontMetrics.size16, weight: .semibold))
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        if progress.total > 0 { counter }
      }
      .padding(.horizontal, MeetPRSpacing.point18)
      .padding(.vertical, MeetPRSpacing.space1)
      .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.point52)
      .foregroundStyle(Color.MeetPR.finishText)
      .background {
        FinishTrainingBackground(
          fraction: finishing && progress.total > 0 ? 1 : progress.fraction)
      }
      .contentShape(.capsule)
    }
    .buttonStyle(PressScaleButtonStyle(dimsWhenDisabled: !finishing))
    .disabled(!isEnabled || isLoading || finishing)
    .accessibilityLabel(title)
    .accessibilityValue(progress.total > 0 ? progress.spoken : "")
  }
}

struct FinishTrainingBackground: View {
  var fraction: CGFloat
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Color.MeetPR.finishBase
      .overlay {
        LinearGradient(
          colors: [.MeetPR.finishStart, .MeetPR.finishEnd],
          startPoint: .leading, endPoint: .trailing
        )
        .mask { FinishTrainingMask(fraction: fraction) }
        .animation(
          reduceMotion ? nil : .easeOut(duration: fraction == 1 ? 0.5 : 0.4),
          value: fraction)
      }
      .clipShape(.capsule)
      .overlay { Capsule().strokeBorder(Color.MeetPR.gold500, lineWidth: 1.5) }
      .background {
        if scheme == .dark {
          Capsule().inset(by: 4).fill(Color.MeetPR.finishBase)
            .shadow(color: Color.MeetPR.gold500.opacity(0.30), radius: 14, y: 4)
        } else {
          Capsule().fill(Color.MeetPR.finishBase)
            .shadow(color: Color.MeetPR.ctaFill.opacity(0.10), radius: 2, y: 1)
          Capsule().inset(by: 6).fill(Color.MeetPR.finishBase)
            .shadow(color: Color.MeetPR.ctaFill.opacity(0.20), radius: 14, y: 6)
        }
      }
      .accessibilityHidden(true)
  }
}

private struct FinishTrainingMask: View, Animatable {
  nonisolated var fraction: CGFloat
  nonisolated var animatableData: CGFloat {
    get { fraction }
    set { fraction = newValue }
  }

  var body: some View {
    GeometryReader { proxy in
      let width = proxy.size.width
      if let fade = TrainingSetProgress.fade(fraction: fraction, width: width) {
        if fade.lowerBound == fade.upperBound {
          Color.white
        } else {
          LinearGradient(
            colors: [
              .white, .white.opacity(0.86), .white.opacity(0.5), .white.opacity(0.14), .clear,
            ],
            startPoint: UnitPoint(x: fade.lowerBound / width, y: 0.5),
            endPoint: UnitPoint(x: fade.upperBound / width, y: 0.5))
        }
      }
    }
  }
}

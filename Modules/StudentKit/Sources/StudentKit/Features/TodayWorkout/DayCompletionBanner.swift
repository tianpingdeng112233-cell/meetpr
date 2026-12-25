import DesignSystem
import SwiftUI

struct DayCompletionBanner: View {
  let totalSets: Int
  var progress: TrainingSetProgress?
  var isPast = false
  let showsUndo: Bool
  let isUndoDisabled: Bool
  let onShowReview: () -> Void
  let onUndo: () -> Void

  private var partial: Bool { (progress?.remaining ?? 0) > 0 }

  var title: String {
    if partial, let progress {
      return StudentStrings.replacing(
        .openProgress, values: [String(progress.done), String(totalSets)])
    }
    return StudentStrings.replacing(
      isPast ? .pastComplete : .dayCompletionBanner001, values: [String(totalSets)])
  }

  var body: some View {
    HStack(spacing: 0) {
      Button(action: onShowReview) {
        HStack(spacing: MeetPRSpacing.space2) {
          if partial, let progress {
            Circle().stroke(Color.MeetPR.borderSubtle, lineWidth: 3)
              .overlay {
                Circle().trim(from: 0, to: progress.fraction)
                  .stroke(Color.MeetPR.gold500, lineWidth: 3)
                  .rotationEffect(.degrees(-90))
              }
              .frame(width: 18, height: 18)
          } else {
            Image(systemName: "checkmark.circle.fill")
              .foregroundStyle(Color.MeetPR.success)
          }
          Text(title)
            .font(.MeetPR.body(size: MeetPRFontMetrics.size15, weight: .semibold))
            .frame(maxWidth: .infinity, alignment: .leading)
          HStack(spacing: MeetPRSpacing.space1) {
            Text(StudentStrings.localized(.dayCompletionBanner002))
            Image(systemName: "chevron.right")
          }
          .font(.MeetPR.body(size: MeetPRFontMetrics.size13))
          .foregroundStyle(Color.MeetPR.textSecondary)
        }
        .padding(.leading, MeetPRSpacing.space4)
        .padding(.trailing, MeetPRSpacing.point10)
        .frame(minHeight: MeetPRSpacing.point52)
        .contentShape(.rect)
      }
      .accessibilityLabel(
        title + ", " + StudentStrings.localized(.dayCompletionBanner002))
      if showsUndo {
        Rectangle().fill(partial ? Color.MeetPR.borderDefault : Color.MeetPR.success.opacity(0.3))
          .frame(width: 1, height: MeetPRSpacing.point22)
          .accessibilityHidden(true)
        Button(action: onUndo) {
          Text(StudentStrings.localized(.finishUndo))
            .font(.MeetPR.body(size: MeetPRFontMetrics.size15, weight: .semibold))
            .padding(.horizontal, MeetPRSpacing.space4)
            .frame(minWidth: MeetPRSpacing.minimumHitTarget, minHeight: MeetPRSpacing.point52)
            .contentShape(.rect)
        }
        .layoutPriority(1)
        .disabled(isUndoDisabled)
        .accessibilityLabel(StudentStrings.localized(.todayWorkoutScreen023))
        .accessibilityIdentifier("training.completedDay.undo")
      }
    }
    .buttonStyle(.plain)
    .foregroundStyle(Color.MeetPR.textPrimary)
    .multilineTextAlignment(.leading)
    .fixedSize(horizontal: false, vertical: true)
    .background(partial ? Color.MeetPR.surfaceCard : Color.MeetPR.successTint, in: .capsule)
    .overlay {
      if partial { Capsule().strokeBorder(Color.MeetPR.borderDefault) }
    }
  }
}

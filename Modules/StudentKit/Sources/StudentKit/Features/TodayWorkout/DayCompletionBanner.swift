import DesignSystem
import SwiftUI

struct DayCompletionBanner: View {
  let totalSets: Int
  let showsUndo: Bool
  let isUndoDisabled: Bool
  let onShowReview: () -> Void
  let onUndo: () -> Void

  var body: some View {
    HStack(spacing: 0) {
      Button(action: onShowReview) {
        HStack(spacing: MeetPRSpacing.space2) {
          Image(systemName: "checkmark.circle.fill")
            .foregroundStyle(Color.MeetPR.success)
          Text(StudentStrings.replacing(.dayCompletionBanner001, values: [String(totalSets)]))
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
        StudentStrings.replacing(.dayCompletionBanner003, values: [String(totalSets)]))
      if showsUndo {
        Rectangle().fill(Color.MeetPR.success.opacity(0.3))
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
    .background(Color.MeetPR.successTint, in: .capsule)
  }
}

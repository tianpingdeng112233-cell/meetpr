import DesignSystem
import SwiftUI

/// A coach badge beside the note. It stands out in a quiet block while the exercise is open, and
/// stays plain when the exercise is folded or finished.
struct ExerciseCoachNote: View {
  let note: String
  let highlighted: Bool
  @ScaledMetric(relativeTo: .subheadline) private var lineSpacing: CGFloat = 5
  @ScaledMetric(relativeTo: .subheadline) private var badgeHeight = MeetPRSpacing.point18
  @ScaledMetric(relativeTo: .subheadline) private var lineHeight = MeetPRSpacing.point22

  var body: some View {
    HStack(alignment: .top, spacing: MeetPRSpacing.space2) {
      Text(StudentStrings.localized(.exerciseCoach))
        .font(.MeetPR.body(size: MeetPRFontMetrics.size11, weight: .semibold))
        .foregroundStyle(highlighted ? Color.MeetPR.coachBadgeText : Color.MeetPR.textMuted)
        .padding(.horizontal, MeetPRSpacing.point6)
        .frame(minHeight: badgeHeight)
        .background(
          highlighted ? Color.MeetPR.coachBadge : Color.MeetPR.setCameraBase,
          in: .rect(cornerRadius: 5)
        )
        .fixedSize()
        .frame(minHeight: lineHeight)
      Text(note)
        .font(
          .MeetPR.body(
            size: MeetPRFontMetrics.size14, weight: highlighted ? .medium : .regular)
        )
        .foregroundStyle(highlighted ? Color.MeetPR.textPrimary : Color.MeetPR.textMuted)
        .multilineTextAlignment(.leading)
        .lineSpacing(lineSpacing)
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: lineHeight)
        .accessibilityIdentifier("allDay.coachNote")
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(highlighted ? MeetPRSpacing.space3 : 0)
    .background(highlighted ? Color.MeetPR.coachNoteBase : .clear, in: .rect(cornerRadius: 12))
    .accessibilityElement(children: .combine)
  }
}

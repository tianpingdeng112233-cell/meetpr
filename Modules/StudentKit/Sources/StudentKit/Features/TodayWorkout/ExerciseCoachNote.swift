import DesignSystem
import SwiftUI

/// A coach badge beside the note. A folded exercise shows bold words alone, an open one sets
/// smaller words in a quiet block, and a finished one steps back.
struct ExerciseCoachNote: View {
  enum Look { case folded, open, done }

  let note: String
  let look: Look
  @ScaledMetric(relativeTo: .subheadline) private var lineSpacing: CGFloat = 5
  @ScaledMetric(relativeTo: .subheadline) private var badgeHeight = MeetPRSpacing.point18
  @ScaledMetric(relativeTo: .subheadline) private var lineHeight = MeetPRSpacing.point22

  private var font: Font {
    switch look {
    case .folded: .MeetPR.body(size: MeetPRFontMetrics.size15, weight: .semibold)
    case .open: .MeetPR.body(size: MeetPRFontMetrics.size14, weight: .medium)
    case .done: .MeetPR.body(size: MeetPRFontMetrics.size14)
    }
  }

  var body: some View {
    HStack(alignment: .top, spacing: MeetPRSpacing.space2) {
      Text(StudentStrings.localized(.exerciseCoach))
        .font(.MeetPR.body(size: MeetPRFontMetrics.size11, weight: .semibold))
        .foregroundStyle(look == .done ? Color.MeetPR.textMuted : Color.MeetPR.coachBadgeText)
        .padding(.horizontal, MeetPRSpacing.point6)
        .frame(minHeight: badgeHeight)
        .background(
          look == .done ? Color.MeetPR.setCameraBase : Color.MeetPR.coachBadge,
          in: .rect(cornerRadius: 5)
        )
        .fixedSize()
        .frame(minHeight: lineHeight)
      Text(note)
        .font(font)
        .foregroundStyle(look == .done ? Color.MeetPR.textMuted : Color.MeetPR.textPrimary)
        .multilineTextAlignment(.leading)
        .lineSpacing(lineSpacing)
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: lineHeight)
        .accessibilityIdentifier("allDay.coachNote")
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(look == .open ? MeetPRSpacing.space3 : 0)
    .background(look == .open ? Color.MeetPR.coachNoteBase : .clear, in: .rect(cornerRadius: 12))
    .accessibilityElement(children: .combine)
  }
}

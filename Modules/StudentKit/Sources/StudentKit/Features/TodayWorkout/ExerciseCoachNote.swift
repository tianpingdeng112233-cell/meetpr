import DesignSystem
import SwiftUI

/// Only the horn is gold: a folded exercise shows bold words alone, an open one sets smaller words
/// in a quiet block, and a finished one steps back.
struct ExerciseCoachNote: View {
  enum Look { case folded, open, done }

  let note: String
  let look: Look
  @ScaledMetric(relativeTo: .subheadline) private var lineSpacing: CGFloat = 5
  @ScaledMetric(relativeTo: .subheadline) private var iconSize = MeetPRSpacing.point22

  private var font: Font {
    switch look {
    case .folded: .MeetPR.body(size: MeetPRFontMetrics.size15, weight: .semibold)
    case .open: .MeetPR.body(size: MeetPRFontMetrics.size14, weight: .medium)
    case .done: .MeetPR.body(size: MeetPRFontMetrics.size14)
    }
  }

  var body: some View {
    HStack(alignment: .top, spacing: MeetPRSpacing.space2) {
      Image(systemName: "megaphone.fill")
        .font(.MeetPR.system(size: MeetPRFontMetrics.size11))
        .foregroundStyle(look == .done ? Color.MeetPR.textMuted : Color.MeetPR.gold900)
        .frame(width: iconSize, height: iconSize)
        .background(
          LinearGradient(
            colors: look == .done
              ? [Color.MeetPR.setCameraBase]
              : [Color.MeetPR.exerciseStart, Color.MeetPR.exerciseEnd],
            startPoint: .top, endPoint: .bottom), in: .circle
        )
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: MeetPRSpacing.point2) {
        if look == .open {
          Text(StudentStrings.localized(.exerciseCoach))
            .font(.MeetPR.body(size: MeetPRFontMetrics.size12, weight: .semibold))
            .foregroundStyle(Color.MeetPR.textMuted)
            .frame(minHeight: iconSize)
        }
        Text(note)
          .font(font)
          .foregroundStyle(look == .done ? Color.MeetPR.textMuted : Color.MeetPR.textPrimary)
          .multilineTextAlignment(.leading)
          .lineSpacing(lineSpacing)
          .lineLimit(nil)
          .fixedSize(horizontal: false, vertical: true)
          .frame(minHeight: iconSize)
          .accessibilityIdentifier("allDay.coachNote")
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(look == .open ? MeetPRSpacing.space3 : 0)
    .background(look == .open ? Color.MeetPR.coachReminder : .clear, in: .rect(cornerRadius: 12))
    .accessibilityElement(children: .combine)
  }
}

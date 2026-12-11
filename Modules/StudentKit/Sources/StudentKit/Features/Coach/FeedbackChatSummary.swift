import CoreModels
import DesignSystem
import SwiftUI

struct FeedbackChatSummary: View {
  let feedback: CoachFeedback
  @Environment(\.locale) private var locale

  var body: some View {
    Group {
      HStack(spacing: MeetPRSpacing.point7) {
        if feedback.readAt == nil {
          Circle().fill(Color.MeetPR.dangerFill).frame(width: 7, height: 7)
        }
        Text(headerText)
          .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
          .foregroundStyle(Color.MeetPR.textSecondary)
      }
      Text(feedback.isRemoved ? StudentStrings.localized(.contentRemoved) : feedback.text)
        .font(.MeetPR.body(size: MeetPRFontMetrics.size15))
        .foregroundStyle(feedback.isRemoved ? Color.MeetPR.textMuted : Color.MeetPR.textPrimary)
    }
  }

  private var headerText: String {
    var parts = [
      StudentStrings.localized(.studentBlackGoldChatView022),
      (feedback.dayDate ?? feedback.postedAt).formatted(
        .dateTime.month(.defaultDigits).day().weekday(.abbreviated).locale(locale)),
    ]
    if let video = feedback.video {
      if let name = StudentExerciseName.display(video, locale: locale) { parts.append(name) }
      if let index = video.setIndex {
        parts.append(
          StudentStrings.replacing(
            .studentChatTimeline003,
            values: [String(SetIndexDisplay.number(forZeroBasedIndex: index))]))
      }
    }
    return parts.joined(separator: " · ")
  }
}

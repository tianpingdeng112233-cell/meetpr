import DesignSystem
import SwiftUI

struct UpdateSkipDemo: View {
  let progress: Double

  var body: some View {
    let visible = updateEase(progress, 0.14, 0.2) - updateEase(progress, 0.58, 0.62)
    ZStack {
      UpdateTrainingDay(skipProgress: progress, progress: 0)
      Color.MeetPR.surfaceFocus.opacity(0.38 * visible)
      VStack(alignment: .leading, spacing: 14) {
        HStack {
          Text(StudentStrings.localized(.skipRequest)).font(.headline)
          Text(WeekDateText.label(Date(timeIntervalSince1970: 1_797_984_000)))
            .foregroundStyle(Color.MeetPR.textMuted)
        }
        let reason = StudentStrings.localized(.skipDemoReason)
        let count = Int(Double(reason.count) * updateEase(progress, 0.25, 0.41))
        Text(count == 0 ? StudentStrings.localized(.skipReason) : String(reason.prefix(count)))
          .foregroundStyle(count == 0 ? Color.MeetPR.textMuted : Color.MeetPR.textPrimary)
          .padding(14)
          .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
          .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.MeetPR.gold500) }
        HStack {
          FinishOption(text: .addedCancel, action: {})
          FinishOption(text: .skipSend, primary: true, action: {})
            .opacity(count == 0 ? 0.4 : 1)
            .updateTap(progress, 0.42, 0.51, 0.57)
        }
        .buttonStyle(.plain).font(.headline)
      }
      .padding(18)
      .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 26))
      .padding(16)
      .opacity(visible)
    }
    .lineLimit(1)
    .minimumScaleFactor(0.65)
  }
}

import CoreModels
import DesignSystem
import SwiftUI

struct PlanHandoffSubtitle: View {
  let summary: StudentPlanHandoff.Entry
  @Environment(\.locale) private var locale

  var body: some View {
    Text(
      StudentStrings.replacing(
        .handoffPlanWeeks,
        values: [summary.name, String(summary.weeks)], locale: locale)
    )
    .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
    .foregroundStyle(Color.MeetPR.textSecondary)
    .fixedSize(horizontal: false, vertical: true)
  }
}

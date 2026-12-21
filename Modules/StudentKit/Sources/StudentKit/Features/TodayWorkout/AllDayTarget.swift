import CoreModels
import DesignSystem
import SwiftUI

struct AllDayTarget: View {
  let value: String
  var body: some View {
    Text(value)
      .font(.MeetPR.body(size: MeetPRFontMetrics.size11))
      .foregroundStyle(Color.MeetPR.textSecondary)
  }
}

struct AllDayOriginalValue: View {
  let value: String
  var body: some View {
    Text(StudentStrings.replacing(.allDayOriginal, values: [value]))
      .font(.MeetPR.body(size: MeetPRFontMetrics.size10))
      .foregroundStyle(Color.MeetPR.textSecondary)
  }
}

extension TodayWorkoutSetRowDraft {
  var topSetHint: String? {
    guard let drop = prescribed.topSetDropKg, !completed, !failed else { return nil }
    guard let actualWeight else { return StudentStrings.localized(.topSetPending) }
    // Only untouched automatic weights express a top-set calculation.
    guard !hasSavedRecord || actualWeight == allDayOriginalWeight,
      isHistoryWeightPrefill != false
    else { return nil }
    return StudentStrings.replacing(
      .topSetFrom, values: [StudentFormatting.decimal(actualWeight + drop)])
  }
}

struct AllDayWeightValue: View {
  let draft: TodayWorkoutSetRowDraft
  let unit: UnitPreference

  var body: some View {
    let range = draft.rangeLabel(unit: unit)
    let changed =
      (range != nil || draft.allDayComparisonWeight != nil)
      && draft.differsFromTargetWeight
    VStack(alignment: .leading, spacing: MeetPRSpacing.point2) {
      HStack(alignment: .firstTextBaseline, spacing: MeetPRSpacing.space1) {
        Text(
          draft.actualWeight.map { UnitDisplay.weightText(kg: $0, unit: unit) }
            ?? (draft.hasRecordedResult ? nil : range)
            ?? (draft.needsTrainingResult
              ? draft.prescribed.topSetDropKg.map { StudentFormatting.topSetDrop([$0], unit: unit) }
              : nil)
            ?? (draft.prescribed.isBodyweight
              ? StudentStrings.localized(.loadTypeBodyweight) : "—")
        )
        .foregroundStyle(
          changed || (draft.isHistoryWeightPrefill == true && !draft.hasSavedRecord)
            ? Color.MeetPR.goldText : Color.MeetPR.textPrimary)
        if draft.actualWeight != nil || (range != nil && !draft.hasRecordedResult) {
          Text(UnitDisplay.weightUnitSuffix(unit))
            .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
            .foregroundStyle(Color.MeetPR.textSecondary)
        }
        if changed, let original = draft.allDayComparisonWeight {
          AllDayOriginalValue(value: UnitDisplay.weightText(kg: original, unit: unit))
        }
      }
      if let hint = draft.topSetHint {
        Text(hint)
          .font(.MeetPR.body(size: MeetPRFontMetrics.size11))
          .foregroundStyle(Color.MeetPR.goldText)
      } else if draft.actualWeight != nil || draft.hasRecordedResult, let range {
        AllDayTarget(value: range)
      }
    }
  }
}

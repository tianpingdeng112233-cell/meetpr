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
    guard prescribed.refRowKey == nil, let drop = prescribed.topSetDropKg, !completed, !failed
    else { return nil }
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

  var editable = true
  var exerciseRows: [TodayWorkoutSetRowDraft] = []
  var showsBodyweight: Bool { draft.displaysBodyweight(in: exerciseRows) }

  var body: some View {
    if showsBodyweight {
      HStack(spacing: MeetPRSpacing.space2) {
        Text(StudentStrings.localized(.bodyweightShort))
        if let added = draft.actualWeight, added != 0 {
          HStack(alignment: .firstTextBaseline, spacing: MeetPRSpacing.point3) {
            Text("+" + UnitDisplay.weightText(kg: added, unit: unit))
              .font(.MeetPR.body(size: MeetPRFontMetrics.size14, weight: .semibold))
            Text(UnitDisplay.weightUnitSuffix(unit))
              .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
              .foregroundStyle(Color.MeetPR.textSecondary)
          }
        } else if editable && !draft.completed && !draft.failed {
          ViewThatFits(in: .horizontal) {
            BodyweightAddLabel(unit: unit, inset: MeetPRSpacing.point11)
            BodyweightAddLabel(unit: unit, inset: MeetPRSpacing.space1)
          }
          .accessibilityHidden(true)
        }
      }
      .lineLimit(1)
      .minimumScaleFactor(0.6)
      .foregroundStyle(Color.MeetPR.textPrimary)
    } else {
      AllDayStandardWeightValue(draft: draft, unit: unit)
    }
  }

  var spokenBodyweight: String {
    guard let weight = draft.actualWeight, weight != 0 else {
      return StudentStrings.localized(editable ? .bodyweightAdd : .loadTypeBodyweight)
    }
    return StudentStrings.replacing(
      unit == .kg ? .bodyweightKilograms : .bodyweightPounds,
      values: [UnitDisplay.weightText(kg: weight, unit: unit)])
  }
}

private struct BodyweightAddLabel: View {
  let unit: UnitPreference
  let inset: CGFloat

  var body: some View {
    Text("＋ " + UnitDisplay.weightUnitSuffix(unit))
      .font(.MeetPR.body(size: MeetPRFontMetrics.size13, weight: .semibold))
      .foregroundStyle(Color.MeetPR.goldText)
      .padding(.horizontal, inset)
      .frame(height: MeetPRSpacing.point28)
      .overlay {
        Capsule().strokeBorder(Color.MeetPR.gold500, lineWidth: MeetPRSpacing.point1)
      }
  }
}

private struct AllDayStandardWeightValue: View {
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
            ?? draft.pendingAnchorText(unit: unit)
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

extension TodayWorkoutSetRowDraft {
  func pendingAnchorText(unit: UnitPreference, summary: Bool = false) -> String? {
    guard needsTrainingResult, actualWeight == nil, prescribed.usesAnchorWeight else { return nil }
    return prescribed.pendingAnchorText(unit: unit, summary: summary)
  }
}

extension PrescribedSet {
  func pendingAnchorText(unit: UnitPreference, summary: Bool = false) -> String? {
    if let drop = topSetDropKg {
      if refRowKey == nil { return StudentFormatting.topSetDrop([drop], unit: unit) }
      let amount = "−" + UnitDisplay.weightText(kg: drop, unit: unit)
      return summary ? amount : amount + " " + UnitDisplay.weightUnitSuffix(unit)
    }
    if hasExplicitAnchor, case .percentage(let pct) = intensity {
      return StudentFormatting.decimal(pct) + "%"
    }
    return nil
  }
}

extension TodayWorkoutViewModel {
  func referenceHint(for row: SetRowDraft, unit: UnitPreference) -> String? {
    let set = row.prescribed
    guard set.hasExplicitAnchor, set.usesAnchorWeight, !row.completed, !row.failed,
      row.actualWeight == row.allDayOriginalWeight, row.isHistoryWeightPrefill != false
    else { return nil }
    let source = weightSuggestionOutcome(forSetID: row.id).percentageSource
    func weight(_ kilograms: Decimal) -> String {
      UnitDisplay.weightText(kg: kilograms, unit: unit) + " " + UnitDisplay.weightUnitSuffix(unit)
    }
    if let lift = set.pctLift, let anchor = source?.anchorKg {
      let metric = source == .e1RM(anchorKg: anchor) ? "e1RM" : "1RM"
      return StudentStrings.replacing(
        .referenceLiftFrom, values: [lift.studentDisplayName, metric, weight(anchor)])
    }
    guard let name = referenceLabel(for: row) else { return nil }
    guard let actual = row.actualWeight else {
      return StudentStrings.replacing(.referencePending, values: [name])
    }
    guard let anchor = source?.anchorKg ?? set.topSetDropKg.map({ actual + $0 }) else {
      return nil
    }
    return StudentStrings.replacing(.referenceFrom, values: [name, weight(anchor)])
  }

  private func referenceLabel(for row: SetRowDraft) -> String? {
    guard let key = row.prescribed.refRowKey, let number = row.prescribed.refSetNumber,
      let day = planDays.first(where: { $0.exercises.contains { $0.rowKey == key } }),
      let target = day.exercises.first(where: { $0.rowKey == key }),
      let set = target.prescribedSets.first(where: { ($0.setNumber ?? $0.setIndex + 1) == number })
    else { return nil }
    let ordinal = StudentStrings.replacing(.referenceSetNumber, values: [String(number)])
    if target.id == row.planExerciseID { return ordinal }
    let name = StudentExerciseName.display(target.exercise)
    var parts: [String] = []
    if day.id != currentDay?.id {
      parts.append("W\(day.weekNumber)")
      let date = displayedPlan?.days.first(where: { $0.id == day.id })?.date ?? day.date
      let weekday = PlanCalendarDayIdentity.utcCalendar.component(.weekday, from: date)
      // Calendar starts at Sunday (1), TrainingDay at Monday (0).
      parts.append(OnboardingLabels.label(TrainingDay.allCases[(weekday + 5) % 7]))
    }
    parts.append(name)
    let repeated = day.exercises.contains {
      $0.id != target.id && StudentExerciseName.display($0.exercise) == name
    }
    if repeated {
      parts.append("\(target.prescribedSets.count)×\(StudentFormatting.loadTypeReps(set))")
    }
    if target.prescribedSets.count > 1 { parts.append(ordinal) }
    return parts.joined(separator: " ")
  }
}

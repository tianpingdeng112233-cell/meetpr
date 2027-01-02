import CoreModels
import DesignSystem
import Foundation

extension TodayWorkoutSetRowDraft {
  func allDayEffortText(for field: MeetPRNumberPad.Field) -> String {
    field == .rir ? actualRIR.map(String.init) ?? "" : actualRPE.map(SetEntryValue.text) ?? ""
  }
}

extension WorkoutKeypadCell {
  static func allDayCells(
    draft: TodayWorkoutSetRowDraft, unit: UnitPreference = .kg,
    effortOverride: MeetPRNumberPad.Field? = nil, rows: [TodayWorkoutSetRowDraft] = []
  ) -> [Self] {
    let effort = effortOverride ?? (draft.allDayEffortMode() == .rir ? .rir : .rpe)
    let bodyweight = draft.displaysBodyweight(in: rows)
    let weight = bodyweight && draft.actualWeight == 0 ? nil : draft.actualWeight
    return [
      Self(
        rowID: draft.id, field: .weight,
        value: UnitDisplay.weightText(kg: weight, unit: unit),
        name: draft.displayExerciseName, number: SetDisplayNumber.number(for: draft),
        unit: UnitDisplay.weightUnitSuffix(unit), isBodyweight: bodyweight),
      Self(
        rowID: draft.id, field: .reps, value: draft.enteredReps.map(String.init) ?? "",
        name: draft.displayExerciseName, number: SetDisplayNumber.number(for: draft),
        allowsEmptyReps: draft.prescribed.isFailure),
      Self(
        rowID: draft.id, field: effort,
        value: draft.allDayEffortText(for: effort),
        name: draft.displayExerciseName, number: SetDisplayNumber.number(for: draft)),
    ]
  }
}

extension WorkoutKeypadSession {
  func openAllDay(
    draft: TodayWorkoutSetRowDraft, viewModel: TodayWorkoutViewModel, field: MeetPRNumberPad.Field
  ) {
    guard viewModel.canWriteRow(draft) else { return }
    viewModel.cancelExerciseAdvance()
    let previousEffort =
      effortField(for: draft.id)
      ?? (draft.allDayEffortMode(previous: viewModel.previousAllDayEffort(for: draft)) == .rir
        ? .rir : .rpe)
    commitCurrentCell()
    guard let draft = viewModel.currentDrafts?.first(where: { $0.id == draft.id }) else { return }
    let dayID = viewModel.currentDay?.id
    let unit = viewModel.onboardingProfile?.unitPreference ?? .kg
    let save: (WorkoutKeypadCell, String) -> Void = { cell, text in
      viewModel.cancelExerciseAdvance()
      viewModel.updateAllDayValue(cell: cell, text: text, dayID: dayID, unit: unit)
    }
    let cells = WorkoutKeypadCell.allDayCells(
      draft: draft, unit: unit,
      effortOverride: field == .rir || field == .rpe ? field : previousEffort,
      rows: viewModel.currentDrafts ?? []
    ).map { original in
      var cell = original
      cell.number = viewModel.allDayDisplayNumber(for: draft)
      cell.isWarmup = draft.isWarmup
      return cell
    }
    open(
      cells: cells,
      at: .init(rowID: draft.id, field: field),
      onChange: { cell, text in if let text { save(cell, text) } },
      allowsEmptyWeight: viewModel.allowsEmptyAllDayWeight(for: draft),
      allowsBackgroundInteraction: true,
      onCommit: { cell, text in
        // Active edits previewed on each digit. A cross-field pick starts at the latest value.
        let before =
          cell.field == field ? draft : viewModel.currentDrafts?.first { $0.id == cell.rowID }
        save(cell, text)
        guard cell.rowID == draft.id, dayID == viewModel.currentDay?.id, let before else { return }
        viewModel.telemetry.edited(
          before: before, after: viewModel.currentDrafts?.first { $0.id == cell.rowID },
          field: cell.field, day: dayID)
      })
    allDayModel = viewModel
    viewModel.beginFailureEdit(draft)
    configureAllDayActions(draft: draft, viewModel: viewModel)
  }
}

struct AllDayWeightHint {
  let weight: String?
  let title: String?
  let effort: String?
  let spokenWeight: String?

  init(draft: TodayWorkoutSetRowDraft, range: ClosedRange<Double>, unit: UnitPreference) {
    if case .rpeRange(let low, let high) = draft.prescribed.intensity {
      effort = StudentFormatting.decimal(low) + "–" + StudentFormatting.decimal(high)
    } else {
      effort = nil
    }
    guard draft.actualWeight == nil else {
      weight = nil
      title = nil
      spokenWeight = nil
      return
    }
    let lower = StudentFormatting.decimal(Decimal(range.lowerBound))
    let upper = StudentFormatting.decimal(Decimal(range.upperBound))
    weight = lower + "–" + upper + " " + UnitDisplay.weightUnitSuffix(unit)
    let target = effort ?? StudentFormatting.decimal(draft.prescribed.rpe)
    title = StudentStrings.replacing(.suggestedRPE, values: [target])
    spokenWeight = StudentStrings.replacing(
      unit == .kg ? .suggestedKilograms : .suggestedPounds, values: [lower, upper])
  }
}

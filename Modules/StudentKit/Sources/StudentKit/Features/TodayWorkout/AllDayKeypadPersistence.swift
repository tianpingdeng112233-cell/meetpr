import CoreModels
import DesignSystem
import Foundation

extension TodayWorkoutViewModel {
  func allowsEmptyAllDayWeight(for draft: SetRowDraft) -> Bool {
    draft.displaysBodyweight(in: currentDrafts ?? []) || allDayWeightRange(for: draft) != nil
  }

  /// Direct edits and fill actions enter the same durable save path.
  func updateAllDayValue(
    cell: WorkoutKeypadCell, text: String, dayID: UUID?, unit: UnitPreference
  ) {
    guard currentDay?.id == dayID,
      let index = currentDrafts?.firstIndex(where: { $0.id == cell.rowID }),
      let draft = currentDrafts?[index], canWriteRow(draft)
    else { return }
    let reps = RepCountInput(text, allowsEmpty: draft.prescribed.isFailure)
    let input = NumberPadTextInput(value: cell.field == .reps ? reps.text : text, field: cell.field)
    guard cell.field == .reps ? reps.value != nil : input.isValid,
      !text.isEmpty || cell.field != .weight || allowsEmptyAllDayWeight(for: draft),
      applyAllDayInput(input, draft: draft, index: index, unit: unit)
    else { return }
    allDaySave = Task {
      guard currentDay?.id == dayID,
        let latestIndex = currentDrafts?.firstIndex(where: { $0.id == cell.rowID })
      else { return }
      _ = await saveAllDayRow(rowIndex: latestIndex)
    }
  }

  private func applyAllDayInput(
    _ input: NumberPadTextInput, draft: SetRowDraft, index: Int, unit: UnitPreference
  ) -> Bool {
    switch input.field {
    case .weight:
      let weight = Decimal(string: input.committedText).map {
        unit == .kg ? $0 : UnitDisplay.rounded($0 / UnitDisplay.lbPerKg, scale: 2)
      }
      guard weight != draft.actualWeight else { return false }
      updateWeight(rowIndex: index, weight: weight)
    case .reps:
      let reps = draft.prescribed.keptReps(Int(input.committedText))
      guard reps != draft.actualReps else { return false }
      updateReps(rowIndex: index, reps: reps)
    case .rpe, .rir:
      rememberAllDayEffort(input.field == .rir ? .rir : .rpe, for: draft)
      let rpe = input.field == .rpe ? Decimal(string: input.committedText) : nil
      let rir = input.field == .rir ? Int(input.committedText) : nil
      // Confirming the default number is still an edit when the badge omitted it.
      let valueChanged = rpe != draft.actualRPE || rir != draft.actualRIR
      guard valueChanged || (rpe != nil && draft.isRPEPlaceholder == true) else { return false }
      updateEffort(rowIndex: index, rpe: rpe, rir: rir)
      // A provenance-only edit must not enqueue an incomplete log over a completion.
      return valueChanged
    }
    return true
  }
}

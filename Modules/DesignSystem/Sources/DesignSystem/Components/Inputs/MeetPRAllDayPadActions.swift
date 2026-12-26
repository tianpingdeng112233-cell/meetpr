import SwiftUI

/// All-day callers supply row operations; other number-pad presentations keep their own actions.
@Observable @MainActor
public final class MeetPRAllDayPadActions {
  let exerciseName: String
  let doneTitle: String
  let effortField: MeetPRNumberPad.Field
  let effortText: () -> String
  let onPickEffort: (String) -> Void
  var editedInput: NumberPadTextInput?
  let canAdd: Bool
  let onAdd: () -> Void
  let onFillUp: () -> Void
  let onFillDown: () -> Void
  let onDone: () -> Void

  public init(
    exerciseName: String, doneTitle: String,
    effortField: MeetPRNumberPad.Field, effortText: @escaping () -> String,
    onPickEffort: @escaping (String) -> Void, canAdd: Bool = true,
    onAdd: @escaping () -> Void, onFillUp: @escaping () -> Void,
    onFillDown: @escaping () -> Void, onDone: @escaping () -> Void
  ) {
    self.exerciseName = exerciseName
    self.doneTitle = doneTitle
    self.effortField = effortField
    self.effortText = effortText
    self.onPickEffort = onPickEffort
    self.canAdd = canAdd
    self.onAdd = onAdd
    self.onFillUp = onFillUp
    self.onFillDown = onFillDown
    self.onDone = onDone
  }
}

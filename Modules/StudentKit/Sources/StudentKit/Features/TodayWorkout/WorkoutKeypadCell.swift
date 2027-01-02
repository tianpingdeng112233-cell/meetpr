import CoreModels
import DesignSystem
import Foundation

struct WorkoutKeypadCell: Identifiable, Sendable {
  struct Address: Hashable, Sendable {
    let rowID: UUID
    let field: MeetPRNumberPad.Field
  }
  let rowID: UUID
  let field: MeetPRNumberPad.Field
  let value: String
  var name = ""
  var number = 1
  var unit: String?
  var isWarmup = false
  var isBodyweight = false
  var allowsEmptyReps = false

  func normalizedText(_ text: String) -> String {
    RepCountInput(text, allowsEmpty: allowsEmptyReps).text
  }

  var id: Address { Address(rowID: rowID, field: field) }

  var fieldTitle: String {
    switch field {
    case .weight: StudentStrings.localized(.keypadWeight)
    case .reps: StudentStrings.localized(.setEntrySheet003)
    case .rpe: "RPE"
    case .rir: "RIR"
    }
  }

  var inlineTitle: String {
    if isBodyweight {
      return StudentStrings.replacing(.loadTypeExtraWeight, values: [unit ?? "kg"])
    }
    return field == .weight ? fieldTitle + " " + (unit ?? "kg") : fieldTitle
  }

  func placeholder(_ suggestion: AllDayWeightHint?, value: String?) -> String? {
    guard value?.isEmpty != false else { return nil }
    switch field {
    case .weight:
      return isBodyweight ? StudentStrings.localized(.bodyweightShort) : suggestion?.weight
    case .rpe: return suggestion?.effort
    case .reps, .rir: return nil
    }
  }

  var allDaySetTitle: String {
    StudentStrings.replacing(isWarmup ? .warmupContext : .loadTypeSet, values: [String(number)])
  }

  var context: String {
    let title = isBodyweight ? inlineTitle : fieldTitle + (unit.map { " " + $0.lowercased() } ?? "")
    return StudentStrings.replacing(.keypadContext, values: [name, String(number), title])
  }

  static func cells(
    row: AccessoryRow, name: String, number: Int, includesEffort: Bool,
    effortMode: ActualEffortMode? = nil
  ) -> [Self] {
    let mode = effortMode ?? row.input.effortMode
    let fields: [MeetPRNumberPad.Field] =
      includesEffort
      ? [.weight, .reps, mode == .rir ? .rir : .rpe] : [.weight, .reps]
    return fields.map { field in
      let value: String
      switch field {
      case .weight: value = row.input.weight
      case .reps: value = row.input.reps
      case .rpe, .rir: value = mode == row.input.effortMode ? row.input.rpe : ""
      }
      return Self(
        rowID: row.id, field: field, value: value, name: name, number: number,
        unit: field == .weight ? UnitDisplay.weightUnitSuffix(row.unit).uppercased() : nil,
        allowsEmptyReps: field == .reps && row.draft.prescribed.isFailure)
    }
  }
}

extension AccessoryRow {
  mutating func setKeypadValue(_ value: String, field: MeetPRNumberPad.Field) {
    switch field {
    case .weight: input.weight = value
    case .reps: input.reps = value
    case .rpe, .rir:
      input.effortMode = field == .rir ? .rir : .rpe
      input.rpe = value
    }
  }
}

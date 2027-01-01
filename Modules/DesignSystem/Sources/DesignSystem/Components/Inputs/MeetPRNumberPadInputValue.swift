import SwiftUI

/// A localized placeholder is display-only; shortcuts preserve the original number.
@MainActor
struct MeetPRNumberPadInputValue {
  let placeholder: String
  private let emptyRepsLabel: String?
  private let initialValue: Double
  private let field: MeetPRNumberPad.Field
  private let minimumWeight: Double

  init(
    value: Double,
    field: MeetPRNumberPad.Field,
    minimumWeight: Double = 20, emptyRepsLabel: String? = nil,
    locale: Locale = .current
  ) {
    self.emptyRepsLabel = field == .reps ? emptyRepsLabel : nil
    self.initialValue = value
    self.field = field
    self.minimumWeight = minimumWeight
    if field == .reps, value == 0, let emptyRepsLabel {
      self.placeholder = emptyRepsLabel
      return
    }
    self.placeholder =
      field == .reps
      ? value.rounded().formatted(.number.precision(.fractionLength(0)).locale(locale))
      : value.formatted(.number.precision(.fractionLength(0...2)).locale(locale))
  }

  func display(_ text: String) -> String {
    guard !text.isEmpty else { return placeholder }
    guard let emptyRepsLabel else { return text }
    let reps = RepCountInput(text, allowsEmpty: true)
    return reps.text.isEmpty ? emptyRepsLabel : reps.text
  }

  func resolve(_ text: String) -> Double {
    let rawValue = Double(text) ?? initialValue
    return MeetPRNumberPad.snapped(rawValue, field: field, minimumWeight: minimumWeight)
  }
}

import DesignSystem

struct SetEntryNumberPadEdit {
  let field: MeetPRNumberPad.Field
  let original: String
  let minimumWeight: Double
  private var text: String?
  private let allowsEmptyReps: Bool

  init(
    field: MeetPRNumberPad.Field, original: String, minimumWeight: Double,
    allowsEmptyReps: Bool = false
  ) {
    self.allowsEmptyReps = allowsEmptyReps && field == .reps
    self.field = field
    self.original = original
    self.minimumWeight = minimumWeight
  }

  var displayText: String { text ?? original }
  @MainActor var valueToSave: Double? {
    if allowsEmptyReps, let text {
      return RepCountInput(text, allowsEmpty: true).value.map(Double.init)
    }
    guard let text, !text.isEmpty, let value = Double(text), value.isFinite, value >= 0 else {
      return nil
    }
    if field == .reps && (!(1...100).contains(value) || value.rounded() != value) { return nil }
    return MeetPRNumberPad.snapped(value, field: field, minimumWeight: minimumWeight)
  }
  mutating func update(_ text: String) {
    self.text = allowsEmptyReps ? RepCountInput(text, allowsEmpty: true).text : text
  }
}

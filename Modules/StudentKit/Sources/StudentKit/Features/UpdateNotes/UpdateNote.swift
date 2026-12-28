struct UpdateNote: Sendable, Equatable {
  enum Demo: Sendable { case dates, history, picker }
  enum Audience: Sendable { case boundCoach }

  let number: Int
  let title: String
  let caption: String
  let demo: Demo
  let audience: Audience
}

extension UpdateNote {
  static let manifest: [Self] = [
    .init(
      number: 1, title: StudentStrings.localized(.updateDates),
      caption: StudentStrings.localized(.updateDatesCaption), demo: .dates, audience: .boundCoach),
    .init(
      number: 1, title: StudentStrings.localized(.updateHistory),
      caption: StudentStrings.localized(.updateHistoryCaption), demo: .history,
      audience: .boundCoach),
    .init(
      number: 1, title: StudentStrings.localized(.updatePicker),
      caption: StudentStrings.localized(.updatePickerCaption), demo: .picker,
      audience: .boundCoach),
  ]
}

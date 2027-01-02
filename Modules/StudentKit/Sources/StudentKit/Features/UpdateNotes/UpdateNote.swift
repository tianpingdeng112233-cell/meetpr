struct UpdateNote: Sendable, Equatable {
  enum Demo: Sendable { case dates, history, picker, failure, videoLength, daySkip }
  enum Audience: Sendable { case boundCoach, daySkip }

  let number: Int
  let title: String
  let caption: String
  let demo: Demo
  let audience: Audience
}

extension UpdateNote {
  static let manifest: [Self] = [
    .init(
      number: 3, title: StudentStrings.localized(.skipUpdate),
      caption: StudentStrings.localized(.skipCaption), demo: .daySkip, audience: .daySkip),
    .init(
      number: 2, title: StudentStrings.localized(.failureUpdate),
      caption: StudentStrings.localized(.failureCaption), demo: .failure, audience: .boundCoach),
    .init(
      number: 2, title: StudentStrings.localized(.updateVideoLength),
      caption: StudentStrings.localized(.updateVideoCaption), demo: .videoLength,
      audience: .boundCoach),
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

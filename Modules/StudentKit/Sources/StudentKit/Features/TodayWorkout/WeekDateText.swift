import Foundation

enum WeekDateText {
  static func weekday(_ date: Date, locale: Locale = .current) -> String {
    var style = Date.FormatStyle().weekday(.abbreviated).locale(locale)
    style.calendar = PlanCalendarDayIdentity.utcCalendar
    style.timeZone = PlanCalendarDayIdentity.utcTimeZone
    return date.formatted(style)
  }

  static func label(_ date: Date, locale: Locale = .current) -> String {
    "\(weekday(date, locale: locale)) \(monthDay(date, locale: locale))"
  }

  static func month(_ date: Date, locale: Locale) -> String {
    var style = Date.FormatStyle().month(.abbreviated).locale(locale)
    style.calendar = PlanCalendarDayIdentity.utcCalendar
    style.timeZone = PlanCalendarDayIdentity.utcTimeZone
    return date.formatted(style)
  }

  static func monthDay(_ date: Date, locale: Locale) -> String {
    let calendar = PlanCalendarDayIdentity.utcCalendar
    if locale.language.languageCode?.identifier == "zh" {
      let month = calendar.component(.month, from: date)
      return "\(month)/\(calendar.component(.day, from: date))"
    }
    var style = Date.FormatStyle().month(.defaultDigits).day().locale(locale)
    style.calendar = calendar
    style.timeZone = PlanCalendarDayIdentity.utcTimeZone
    return date.formatted(style)
  }

  static func summary(from: Date, to target: Date, locale: Locale = .current) -> String {
    let home = TrainingSequenceLayout.monday(containing: from)
    let next = TrainingSequenceLayout.monday(containing: target)
    if abs(TrainingSequenceLayout.distance(from: home, to: next)) > 7 {
      return "\(label(from, locale: locale)) → \(label(target, locale: locale))"
    }
    let day = weekday(target, locale: locale)
    let destination =
      home == next
      ? day
      : StudentStrings.localizedInLanguage(
        next < home ? .weekDatesPrevious : .weekDatesNext, locale: locale
      ).replacing("{0}", with: day)
    return "\(weekday(from, locale: locale)) → \(destination)"
  }

  static func uniformShift(days: [TrainingSequenceDay], changes: [WeekDateChange]) -> Int? {
    guard changes.count > 2, let first = changes.first, first.target > first.from else {
      return nil
    }
    let unfinished = days.filter { $0.state != .completed }
    guard unfinished.suffix(changes.count).map(\.id) == changes.map(\.dayID) else { return nil }
    let delta = TrainingSequenceLayout.distance(from: first.from, to: first.target)
    return changes.allSatisfy {
      TrainingSequenceLayout.distance(from: $0.from, to: $0.target) == delta
    } ? delta : nil
  }

  static func message(
    days: [TrainingSequenceDay], changes: [WeekDateChange], locale: Locale = .current
  ) -> String {
    let rows = changes.compactMap { change in
      days.first { $0.id == change.dayID }.map { ($0, change) }
    }
    if changes.count > 2, changes.allSatisfy({ $0.target > $0.from }),
      let (day, change) = rows.first
    {
      let shift = uniformShift(days: days, changes: changes)
      let detail = StudentStrings.replacing(
        shift == nil ? .dateCalendarPushMessage : .dateCalendarShiftMessage,
        values: [String(shift ?? (changes.count - 1))], locale: locale, explicitLanguage: true)
      return [
        StudentStrings.localizedInLanguage(.weekDatesPlanMessage, locale: locale),
        "W\(day.day.weekNumber)D\(day.dayNumber) \(label(change.from, locale: locale)) → "
          + label(change.target, locale: locale),
        detail,
      ].joined(separator: "\n")
    }
    let weeks = Set(rows.map { $0.0.day.weekNumber })
    let header: String
    if weeks.count == 1, let week = weeks.first {
      header = StudentStrings.localizedInLanguage(.weekDatesMessage, locale: locale)
        .replacing("{0}", with: String(week))
    } else {
      header = StudentStrings.localizedInLanguage(.weekDatesPlanMessage, locale: locale)
    }
    let lines = rows.map { item, change in
      let prefix = weeks.count == 1 ? "" : "W\(item.day.weekNumber)"
      return "\(prefix)D\(item.dayNumber) \(label(change.from, locale: locale)) → "
        + label(change.target, locale: locale)
    }
    return ([header] + lines).joined(separator: "\n")
  }
}

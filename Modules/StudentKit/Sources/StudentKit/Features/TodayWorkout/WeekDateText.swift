import Foundation

enum WeekDateText {
  static func weekday(_ date: Date, locale: Locale = .current) -> String {
    var style = Date.FormatStyle().weekday(.abbreviated).locale(locale)
    style.calendar = PlanCalendarDayIdentity.utcCalendar
    style.timeZone = PlanCalendarDayIdentity.utcTimeZone
    return date.formatted(style)
  }

  static func label(_ date: Date, locale: Locale = .current) -> String {
    let calendar = PlanCalendarDayIdentity.utcCalendar
    let weekday = weekday(date, locale: locale)
    if locale.language.languageCode?.identifier == "zh" {
      let month = calendar.component(.month, from: date)
      return "\(weekday) \(month)/\(calendar.component(.day, from: date))"
    }
    var style = Date.FormatStyle().month(.defaultDigits).day().locale(locale)
    style.calendar = calendar
    style.timeZone = PlanCalendarDayIdentity.utcTimeZone
    return "\(weekday) \(date.formatted(style))"
  }

  static func summary(from: Date, to target: Date, locale: Locale = .current) -> String {
    let home = TrainingSequenceLayout.monday(containing: from)
    let next = TrainingSequenceLayout.monday(containing: target)
    let day = weekday(target, locale: locale)
    let destination =
      home == next
      ? day
      : StudentStrings.localizedInLanguage(
        next < home ? .weekDatesPrevious : .weekDatesNext, locale: locale
      ).replacing("{0}", with: day)
    return "\(weekday(from, locale: locale)) → \(destination)"
  }

  static func message(
    days: [TrainingSequenceDay], changes: [WeekDateChange], locale: Locale = .current
  ) -> String {
    let rows = changes.compactMap { change in
      days.first { $0.id == change.dayID }.map { ($0, change) }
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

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

  static func message(week: Int, changes: [WeekDateChange]) -> String {
    let header = StudentStrings.replacing(.weekDatesMessage, values: [String(week)])
    let rows = changes.map { "D\($0.number) \(label($0.from)) → \(label($0.target))" }
    return ([header] + rows).joined(separator: "\n")
  }
}

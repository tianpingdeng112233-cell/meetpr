import CoreModels
import Foundation

enum SelfClock {
  static func day(_ date: Date, calendar: Calendar = .current) -> String {
    key(StudentSetLog.gymDay(of: date, calendar: calendar), calendar: calendar)
  }
  static func key(_ date: Date, calendar: Calendar = .current) -> String {
    date.formatted(Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day())
  }
  static func date(_ key: String, calendar: Calendar = .current) -> Date {
    (try? Date(
      key, strategy: Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day()))
      ?? .distantPast
  }
  static func offset(_ key: String, by days: Int, calendar: Calendar = .current) -> String {
    let start = date(key, calendar: calendar)
    return Self.key(
      calendar.date(byAdding: .day, value: days, to: start) ?? start, calendar: calendar)
  }
  static func monday(_ day: String) -> String {
    let weekday = Calendar.current.component(.weekday, from: date(day))
    return offset(day, by: -((weekday + 5) % 7))
  }
  static func streak(_ days: [String], today: String) -> Int {
    let weeks = Set(days.map(monday))
    var week = monday(today)
    if !weeks.contains(week) { week = offset(week, by: -7) }
    var count = 0
    while weeks.contains(week) {
      count += 1
      week = offset(week, by: -7)
    }
    return count
  }
}

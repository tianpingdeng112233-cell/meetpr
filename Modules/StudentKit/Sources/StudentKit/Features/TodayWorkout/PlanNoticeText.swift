import Foundation

struct PlanNoticeText: Sendable {
  struct Row: Sendable {
    let week: Int
    let dates: [Date]
  }

  let accept: String
  let close: String
  let title: String
  let summary: String
  let rows: [Row]
  let more: String?
  let hint: String?
  let toast: String

  init(_ notice: PlanNotice, coach: String?, locale: Locale = .current) {
    func text(_ key: StudentStrings.Key, _ values: String...) -> String {
      StudentStrings.replacing(key, values: values, locale: locale, explicitLanguage: true)
    }
    func range(_ weeks: [Int]) -> String {
      guard let first = weeks.first, let last = weeks.last else { return "" }
      if first != last, last - first + 1 == weeks.count { return "W\(first)–W\(last)" }
      return StudentStrings.listSeparated(weeks.map { "W\($0)" }, locale: locale)
    }
    let display = coach?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    accept = text(.noticeAccept)
    close = text(.calendarClose)
    title = text(
      notice.kind == .new ? .noticeNew : .noticeExtension,
      display.isEmpty ? text(.bindGateView004) : display)
    let byWeek = Dictionary(grouping: notice.days, by: \.weekNumber)
    let weeks = byWeek.keys.sorted()
    let label = range(weeks)
    let count = String(notice.days.count)
    let key: StudentStrings.Key
    switch notice.kind {
    case .new:
      key = .noticeCount
      toast = text(.noticeAccepted)
    case .extended:
      key = .noticeWhole
      toast = text(.noticeAdded, label)
    case .partial:
      key = .noticePartial
      toast = text(.noticePartialAccepted, label, count)
    }
    summary = notice.name + " · " + text(key, label, count)
    hint = notice.isUpcoming && notice.kind == .new ? text(.noticeHint) : nil
    rows = weeks.prefix(notice.kind == .new ? 1 : 2).flatMap { week -> [Row] in
      let dates = byWeek[week, default: []].map(\.date)
      return stride(from: 0, to: dates.count, by: 7).map {
        Row(week: week, dates: Array(dates.dropFirst($0).prefix(7)))
      }
    }
    more =
      notice.kind != .new && weeks.count > 2
      ? text(.noticeMore, range(Array(weeks.dropFirst(2)))) : nil
  }
}

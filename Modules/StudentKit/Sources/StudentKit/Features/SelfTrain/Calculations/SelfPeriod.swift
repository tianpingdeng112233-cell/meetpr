import CoreModels
import Foundation

struct SelfPeriodRow: Sendable {
  let title: String
  let volume: Double
  let count: Int
  let minutes: Int?

  init(_ title: String, _ workouts: [SelfWorkout]) {
    self.title = title
    volume = workouts.reduce(0) { $0 + SelfStats($1.checked).volume }.rounded()
    count = workouts.count
    let timed = workouts.compactMap(\.minutes)
    minutes =
      timed.isEmpty ? nil : Int((Double(timed.reduce(0, +)) / Double(timed.count)).rounded())
  }
}

struct SelfPeriod: Sendable {
  struct Change: Sendable {
    let lift: LiftFamily?
    let first: Double?
    let last: Double?
  }
  let summary: SelfPeriodRow
  let rows: [SelfPeriodRow]
  let changes: [Change]

  init(ledger: SelfLedger, selected: String, yearly: Bool, today: String) {
    let prefix = selected.prefix(yearly ? 4 : 7)
    let workouts = ledger.history.filter { $0.day.hasPrefix(prefix) && $0.day <= today }
    summary = SelfPeriodRow("", workouts)
    if yearly {
      let months = Dictionary(grouping: workouts) { String($0.day.prefix(7)) }
      rows = months.keys.sorted().map {
        SelfPeriodRow(SelfClock.date($0 + "-01").formatted(.dateTime.month()), months[$0] ?? [])
      }
    } else {
      rows = Self.weeks(workouts, start: String(prefix) + "-01", today: today)
    }
    let trend = SelfTrendData(ledger: ledger, kind: .e1rm, today: today)
    let lifts = LiftFamily.allCases.map { lift in
      let points = trend.series(lift).filter { $0.day.hasPrefix(prefix) }
      return Change(
        lift: lift, first: points.first?.value, last: points.count > 1 ? points.last?.value : nil)
    }
    // A total must exist on a single day, including values carried in from the prior period.
    let start = String(prefix) + (yearly ? "-01-01" : "-01")
    let calendar = Calendar.current
    let next = calendar.date(byAdding: yearly ? .year : .month, value: 1, to: SelfClock.date(start))
    let end = min(today, next.map { SelfClock.key($0 - 1) } ?? today)
    func edge(_ day: String, step: Int) -> Double? {
      guard !workouts.isEmpty else { return nil }
      var cursor = day
      while cursor >= start && cursor <= end {
        if let value = trend.value(nil, on: cursor) { return value }
        cursor = SelfClock.offset(cursor, by: step)
      }
      return nil
    }
    changes = lifts + [Change(lift: nil, first: edge(start, step: 1), last: edge(end, step: -1))]
  }

  static func dayRange(_ start: String, _ end: String, language: InterfaceLanguage = .current)
    -> String
  {
    let first = String(Int(start.suffix(2)) ?? 1)
    let last = String(Int(end.suffix(2)) ?? 1)
    let span = first == last ? first : first + "–" + last
    return selfText("stats.dayRange", ["range": span], language: language)
  }

  private static func weeks(_ workouts: [SelfWorkout], start: String, today: String)
    -> [SelfPeriodRow]
  {
    var result: [SelfPeriodRow] = []
    var day = start
    let calendar = Calendar.current
    let first = SelfClock.date(start)
    let length = calendar.range(of: .day, in: .month, for: first)?.count ?? 28
    let last = SelfClock.offset(start, by: length - 1)
    while day <= min(last, today) {
      let end = min(last, SelfClock.offset(SelfClock.monday(day), by: 6))
      let range = dayRange(day, end)
      result.append(SelfPeriodRow(range, workouts.filter { (day...end).contains($0.day) }))
      day = SelfClock.offset(end, by: 1)
    }
    return result
  }
}

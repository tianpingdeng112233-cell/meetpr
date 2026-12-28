import Foundation

struct WorkoutWeek: Identifiable, Equatable, Sendable {
  let id: Date
  let leading: Int
  let days: [Date]
}

struct WorkoutCalendarRange: Equatable, Sendable {
  let calendar: Calendar
  let months: [Date]
  let bounds: ClosedRange<Date>

  init(_ dates: ClosedRange<Date>, calendar: Calendar) {
    self.calendar = calendar
    let start = calendar.dateInterval(of: .month, for: dates.lowerBound)?.start ?? dates.lowerBound
    let end = calendar.dateInterval(of: .month, for: dates.upperBound)?.start ?? dates.upperBound
    bounds = start...end
    let distance = calendar.dateComponents([.month], from: start, to: end).month ?? 0
    months = (0...distance).compactMap { calendar.date(byAdding: .month, value: $0, to: start) }
  }

  func month(of date: Date) -> Date {
    calendar.dateInterval(of: .month, for: date)?.start ?? date
  }

  func select(year: Int, month: Int) -> Date? {
    guard (1...12).contains(month),
      let date = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
      bounds.contains(date)
    else { return nil }
    return date
  }

  func shift(_ date: Date, by delta: Int) -> Date? {
    guard let result = calendar.date(byAdding: .month, value: delta, to: month(of: date)),
      bounds.contains(result)
    else { return nil }
    return result
  }

  func weeks(in month: Date) -> [WorkoutWeek] {
    let first = self.month(of: month)
    guard let days = calendar.range(of: .day, in: .month, for: first) else { return [] }
    let leading = (calendar.component(.weekday, from: first) + 5) % 7
    return stride(from: -leading, to: days.count, by: 7).compactMap { start in
      let dates = (max(0, start)..<min(days.count, start + 7)).compactMap {
        calendar.date(byAdding: .day, value: $0, to: first)
      }
      guard let id = dates.first else { return nil }
      return WorkoutWeek(id: id, leading: max(0, -start), days: dates)
    }
  }
}

enum WorkoutCalendarMode: String, CaseIterable, Sendable {
  case names, moves, detail, list

  func pinch(_ scale: CGFloat) -> Self {
    if scale > 1.28 {
      if self == .names { return .moves }
      if self == .moves { return .detail }
    } else if scale < 0.78 {
      if self == .detail { return .moves }
      if self == .moves { return .names }
    }
    return self
  }
}

struct WorkoutViewport: Sendable {
  struct Anchor: Sendable {
    let week: Date
    let top: CGFloat

    func offset(afterLayoutAt newTop: CGFloat, currentOffset: CGFloat) -> CGFloat {
      currentOffset + newTop - top
    }
  }

  let weeks: [Date: ClosedRange<CGFloat>]
  let height: CGFloat

  func anchor(at y: CGFloat) -> Anchor? {
    func distance(_ frame: ClosedRange<CGFloat>) -> CGFloat {
      max(0, frame.lowerBound - y, y - frame.upperBound)
    }
    guard let closest = weeks.min(by: { distance($0.value) < distance($1.value) }) else {
      return nil
    }
    return Anchor(week: closest.key, top: closest.value.lowerBound)
  }

  func showToday(week: Date) -> Bool {
    guard let top = weeks[week]?.lowerBound else { return true }
    return top < -20 || top > height - 50
  }
}

extension WorkoutCalendarRange {
  func selection(in month: Date, today: Date, workouts: Set<Date>) -> Date {
    let current = self.month(of: today)
    let dates = weeks(in: month).flatMap(\.days).filter { workouts.contains($0) }
    if month < current { return dates.last ?? month }
    if month > current { return dates.first ?? month }
    return dates.last { $0 <= today } ?? today
  }
}

extension String {
  /// Label width in Chinese characters. Latin letters and digits take about 0.6 of one.
  var workoutLabelUnits: Double {
    reduce(0) { $0 + ($1.isASCII ? 0.61 : 1) }
  }
}

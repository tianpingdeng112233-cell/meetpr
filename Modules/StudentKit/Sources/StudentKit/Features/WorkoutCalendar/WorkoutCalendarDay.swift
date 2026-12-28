import Foundation

/// Targets belong to the caller. A move without its own target inherits its label's.
struct WorkoutCalendarDay<Target: Hashable & Sendable>: Hashable, Sendable {
  enum Style: Hashable, Sendable {
    case filled, outline, green
  }

  struct Segment: Hashable, Sendable {
    let setsAndReps: String
    let weight: String
  }

  struct Move: Hashable, Sendable {
    let name: String
    var segments: [Segment] = []
    var target: Target?
  }

  enum Entry: Hashable, Sendable {
    case label(String, style: Style, moves: [Move] = [], target: Target, spoken: String? = nil)
    case jump(String, target: Target, spoken: String)

    var accessibilityLabel: String {
      switch self {
      case .label(let name, _, _, _, let spoken): spoken ?? name
      case .jump(_, _, let spoken): spoken
      }
    }
  }

  let entries: [Entry]
  var target: Target?

  var hasWorkout: Bool {
    entries.contains { if case .label = $0 { true } else { false } }
  }
}

/// Dates are local calendar days. Keys are normalized here, once per data change.
struct WorkoutCalendarData<Target: Hashable & Sendable>: Equatable, Sendable {
  let range: WorkoutCalendarRange
  let today: Date
  let days: [Date: WorkoutCalendarDay<Target>]
  let workouts: Set<Date>
  let weeks: [WorkoutWeek]
  let todayWeek: Date?

  init(
    range: ClosedRange<Date>, days: [Date: WorkoutCalendarDay<Target>],
    today: Date = .now, calendar: Calendar = Calendar(identifier: .gregorian)
  ) {
    let months = WorkoutCalendarRange(range, calendar: calendar)
    let date = calendar.startOfDay(for: today)
    let weeks = months.months.flatMap { months.weeks(in: $0) }
    self.range = months
    self.today = date
    self.weeks = weeks
    todayWeek = weeks.first { $0.days.contains(date) }?.id
    self.days = Dictionary(
      days.map { (calendar.startOfDay(for: $0.key), $0.value) },
      uniquingKeysWith: { first, second in
        WorkoutCalendarDay(
          entries: first.entries + second.entries,
          target: first.target ?? second.target)
      })
    workouts = Set(self.days.compactMap { $0.value.hasWorkout ? $0.key : nil })
  }

  var initialMonth: Date {
    min(range.bounds.upperBound, max(range.bounds.lowerBound, range.month(of: today)))
  }

  func selection(in month: Date) -> Date {
    range.selection(in: month, today: today, workouts: workouts)
  }
}

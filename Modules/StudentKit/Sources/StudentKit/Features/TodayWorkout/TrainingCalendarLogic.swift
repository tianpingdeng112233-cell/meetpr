import CoreModels
import Foundation

enum TrainingSequenceDayState: Equatable, Sendable {
  case completed
  case current
  case upcoming
}

struct TrainingSequenceDay: Equatable, Identifiable, Sendable {
  let day: StudentPlanDay
  let dayNumber: Int
  let state: TrainingSequenceDayState
  let isSelected: Bool

  var id: UUID { day.id }
}

struct TrainingSequenceWeek: Equatable, Identifiable, Sendable {
  let weekNumber: Int
  let days: [TrainingSequenceDay]

  var id: Int { weekNumber }
  var completedCount: Int { days.filter { $0.state == .completed }.count }
  var state: TrainingSequenceDayState {
    if days.contains(where: { $0.state == .current }) { return .current }
    return completedCount == days.count ? .completed : .upcoming
  }
}

struct TrainingWeekPosition: Equatable, Sendable {
  var selectedDayID: UUID?
  var monday: Date?
}

struct TrainingSequencePage: Equatable, Sendable {
  let weeks: [TrainingSequenceWeek]
  let currentWeekNumber: Int?
  let visibleWeek: TrainingSequenceWeek?
  let currentSelection: UUID?
  let monday: Date?
  let range: ClosedRange<Date>?

  var days: [TrainingSequenceDay] { weeks.flatMap(\.days) }
  var calendarCells: [TrainingSequenceCalendarCell] { monday.map(cells(on:)) ?? [] }
  var vacatedCoachDates: Set<Date> {
    Set(days.compactMap { $0.day.coachDate }).subtracting(days.map { $0.day.date })
  }

  func cells(on monday: Date) -> [TrainingSequenceCalendarCell] {
    let days = self.days
    return (0..<7).map { offset in
      let date = TrainingSequenceLayout.adding(days: offset, to: monday)
      if let day = days.first(where: { PlanCalendarDayIdentity.isSameUTCDate($0.day.date, date) }) {
        return .training(day)
      }
      return .rest(date)
    }
  }

  var showsWeekIndicators: Bool { !weeks.isEmpty && weeks.count <= 8 }

  func adjacentMonday(forward: Bool) -> Date? {
    guard let monday, let range else { return nil }
    let next = TrainingSequenceLayout.adding(days: forward ? 7 : -7, to: monday)
    return range.contains(next) ? next : nil
  }

  func selection(on monday: Date) -> UUID? {
    let items = cells(on: monday).compactMap(\.trainingDay)
    return items.first { $0.id == currentSelection && $0.state != .completed }?.id
      ?? items.first { $0.state != .completed }?.id ?? items.first?.id
  }
}

enum TrainingDatePlacement: Equatable, Sendable {
  case unavailable
  case beyondPlan
  case move([UUID: Date])
}

extension TrainingSequencePage {
  func calendarSource(on date: Date) -> TrainingSequenceDay? {
    let visible = calendarCells.compactMap(\.trainingDay).filter { $0.state != .completed }
    return visible.first { $0.day.date == date } ?? visible.first(where: \.isSelected)
      ?? visible.first ?? days.first { $0.state != .completed }
  }

  func calendarWeeks(for source: Date, start: Date, today: Date) -> [Date] {
    let selected = TrainingSequenceLayout.monday(containing: source)
    let shown = monday ?? selected
    let first = min(
      selected,
      max(
        TrainingSequenceLayout.monday(containing: start),
        TrainingSequenceLayout.adding(days: -21, to: shown)))
    let last = max(
      selected, TrainingSequenceLayout.adding(days: 28, to: shown),
      TrainingSequenceLayout.adding(days: 21, to: TrainingSequenceLayout.monday(containing: today)))
    let span = TrainingSequenceLayout.distance(from: first, to: last)
    return stride(from: 0, through: span, by: 7).map {
      TrainingSequenceLayout.adding(days: $0, to: first)
    }
  }

  func hasMovableDay(window: TrainingDateWindow, today: Date) -> Bool {
    calendarCells.contains { cell in
      guard let day = cell.trainingDay, day.state != .completed else { return false }
      return calendarWeeks(for: cell.date, start: window.from, today: today).contains { week in
        (0..<7).contains { offset in
          let date = TrainingSequenceLayout.adding(days: offset, to: week)
          if case .move = placement(of: day.id, to: date, window: window) { return true }
          return false
        }
      }
    }
  }

  func placement(
    of id: UUID, to date: Date, window: TrainingDateWindow?, shiftRest: Bool = false,
    baseline: [UUID: Date] = [:]
  ) -> TrainingDatePlacement {
    func effective(_ item: TrainingSequenceDay) -> Date { baseline[item.id] ?? item.day.date }
    let ordered = days
    let movable = ordered.filter { $0.state != .completed }
    let completed = Set(ordered.filter { $0.state == .completed }.map { $0.day.date })
    guard let window, let index = movable.firstIndex(where: { $0.id == id }),
      date != effective(movable[index]), date >= window.from, !completed.contains(date),
      index == 0 || date > effective(movable[index - 1])
    else { return .unavailable }
    if let end = window.end, date > end { return .beyondPlan }

    let delta = TrainingSequenceLayout.distance(from: effective(movable[index]), to: date)
    let shift = shiftRest && delta > 0
    var changes = [id: date]
    var previous = date
    for item in movable.dropFirst(index + 1) {
      if !shift && effective(item) > previous { break }
      let requested = TrainingSequenceLayout.adding(days: shift ? delta : 0, to: effective(item))
      let target = nextFreeDate(requested, after: previous, completed: completed)
      if let end = window.end, target > end { return .beyondPlan }
      changes[item.id] = target
      previous = target
    }
    return .move(changes)
  }

  /// The effective coach schedule may have to skip a completed workout.
  var resetDates: [UUID: Date] {
    let ordered = days
    let completed = Set(ordered.filter { $0.state == .completed }.map { $0.day.date })
    var previous: Date?
    var moves = [UUID: Date]()
    for item in ordered where item.state != .completed {
      let target = nextFreeDate(
        item.day.coachDate ?? item.day.date, after: previous, completed: completed)
      if target != item.day.date { moves[item.id] = target }
      previous = target
    }
    return moves
  }

  private func nextFreeDate(_ requested: Date, after previous: Date?, completed: Set<Date>) -> Date
  {
    var target = max(
      requested, previous.map { TrainingSequenceLayout.adding(days: 1, to: $0) } ?? requested)
    while completed.contains(target) {
      target = TrainingSequenceLayout.adding(days: 1, to: target)
    }
    return target
  }
}

enum TrainingSequenceLayout {
  static func monday(containing date: Date) -> Date {
    let calendar = PlanCalendarDayIdentity.utcCalendar
    let offset = (calendar.component(.weekday, from: date) + 5) % 7
    return adding(days: -offset, to: calendar.startOfDay(for: date))
  }

  static func distance(from start: Date, to end: Date) -> Int {
    PlanCalendarDayIdentity.utcCalendar.dateComponents([.day], from: start, to: end).day ?? 0
  }

  static func adding(days: Int, to date: Date) -> Date {
    PlanCalendarDayIdentity.utcCalendar.date(byAdding: .day, value: days, to: date) ?? date
  }

  static func isBehind(
    _ day: StudentPlanDay, today: Date, calendar: Calendar = WorkoutDatePolicy.deviceCalendar
  ) -> Bool {
    day.completedAt == nil && recommendationAge(day, today: today, calendar: calendar) > 0
  }

  static func daysBehind(
    days: [StudentPlanDay], today: Date, calendar: Calendar = WorkoutDatePolicy.deviceCalendar
  ) -> Int {
    guard let cursor = StudentPlanSequence(days: days).cursorDay else { return 0 }
    return max(0, recommendationAge(cursor, today: today, calendar: calendar))
  }

  private static func recommendationAge(
    _ day: StudentPlanDay, today: Date, calendar: Calendar
  ) -> Int {
    PlanCalendarDayIdentity.dayOffset(
      fromPlanDate: day.date, toSelectedDate: today, selectedCalendar: calendar) ?? 0
  }

  static func page(
    days: [StudentPlanDay], selectedDayID: UUID?, monday: Date? = nil, defaultDayID: UUID? = nil
  ) -> TrainingSequencePage {
    let current =
      days.first { $0.id == defaultDayID && $0.completedAt == nil }?.id
      ?? initialSelection(days: days, explicitDayID: nil)
    let selection = days.first { $0.id == selectedDayID }?.id ?? current
    let weeks = makeWeeks(days: days, selectedDayID: selection)
    let dates = days.flatMap { [$0.date, $0.coachDate ?? $0.date] }
    let range: ClosedRange<Date>?
    if let first = dates.min(), let last = dates.max() {
      range = Self.monday(containing: first)...Self.monday(containing: last)
    } else {
      range = nil
    }
    let selectedPage = days.first { $0.id == selection }.map { Self.monday(containing: $0.date) }
    let shown = monday.flatMap { range?.contains($0) == true ? $0 : nil } ?? selectedPage
    return TrainingSequencePage(
      weeks: weeks,
      currentWeekNumber: currentWeekNumber(days: days),
      visibleWeek: weeks.first { $0.days.contains { $0.isSelected } },
      currentSelection: current, monday: shown, range: range
    )
  }

  /// The cursor order is defined only by backend spec 035 §术语与排序正典.
  static func makeWeeks(
    days: [StudentPlanDay],
    selectedDayID: UUID?
  ) -> [TrainingSequenceWeek] {
    let sequence = StudentPlanSequence(days: days)
    let cursorID = sequence.cursorDay?.id
    let groups = Dictionary(grouping: sequence.orderedDays, by: \.weekNumber)
    return groups.keys.sorted().map { weekNumber in
      let weekDays = groups[weekNumber] ?? []
      let numbers = StudentPlanSequence.dayNumbers(inWeek: weekDays)
      return TrainingSequenceWeek(
        weekNumber: weekNumber,
        days: (groups[weekNumber] ?? []).map { day in
          TrainingSequenceDay(
            day: day,
            dayNumber: numbers[day.id] ?? 1,
            state: day.completedAt != nil
              ? .completed : (day.id == cursorID ? .current : .upcoming),
            isSelected: day.id == selectedDayID
          )
        }
      )
    }
  }

  static func initialSelection(days: [StudentPlanDay], explicitDayID: UUID?) -> UUID? {
    let sequence = StudentPlanSequence(days: days)
    if let explicitDayID, sequence.orderedDays.contains(where: { $0.id == explicitDayID }) {
      return explicitDayID
    }
    return sequence.cursorDay?.id ?? sequence.orderedDays.last?.id
  }

  static func currentWeekNumber(days: [StudentPlanDay]) -> Int? {
    let sequence = StudentPlanSequence(days: days)
    return (sequence.cursorDay ?? sequence.orderedDays.last)?.weekNumber
  }

}

enum TrainingSequenceText {
  static func code(for day: StudentPlanDay, in days: [StudentPlanDay]) -> String {
    let week = days.filter { $0.weekNumber == day.weekNumber }
    let number = StudentPlanSequence.dayNumbers(inWeek: week)[day.id]
    return "W\(day.weekNumber)D\(number.map(String.init) ?? "—")"
  }

  static func recommendation(_ date: Date) -> String {
    let calendar = PlanCalendarDayIdentity.utcCalendar
    let components = calendar.dateComponents([.month, .day, .weekday], from: date)
    let weekdays = [
      StudentStrings.localized(.trainingCalendarLogic001),
      StudentStrings.localized(.trainingCalendarLogic002),
      StudentStrings.localized(.trainingCalendarLogic003),
      StudentStrings.localized(.trainingCalendarLogic004),
      StudentStrings.localized(.trainingCalendarLogic005),
      StudentStrings.localized(.trainingCalendarLogic006),
      StudentStrings.localized(.trainingCalendarLogic007),
    ]
    let weekdayIndex = (components.weekday ?? 1) - 1
    let weekday = weekdays.indices.contains(weekdayIndex) ? weekdays[weekdayIndex] : ""
    return StudentStrings.replacing(
      .trainingCalendarLogic008,
      values: ["\(components.month ?? 0)", "\(components.day ?? 0)", "\(weekday)"])
  }

  static func dayName(_ day: StudentPlanDay, locale: Locale = .current) -> String {
    let families = MainLiftExerciseFamilyResolver.families(in: day)
    guard !families.isEmpty else {
      return StudentStrings.localized(.trainingCalendarLogic009, locale: locale)
    }
    if families.count == 3 {
      return StudentStrings.localized(.trainingCalendarLogic010, locale: locale)
    }
    let separator = locale.language.languageCode?.identifier == "en" ? " / " : ""
    let names = families.map { $0.studentDisplayName(locale: locale) }.joined(separator: separator)
    return StudentStrings.replacing(.trainingCalendarLogic011, values: [names], locale: locale)
  }

  static func unlockMessage(after day: StudentPlanDay) -> String {
    StudentStrings.replacing(
      .trainingCalendarLogic012,
      values: ["\(day.weekNumber)", "\(TrainingDayPresentation.dayName(day))"])
  }

  static func exerciseSummary(_ day: StudentPlanDay) -> String {
    let sets = day.exercises.reduce(0) { $0 + $1.prescribedSets.count }
    return StudentStrings.replacing(.todayWorkoutScreen018, values: ["\(day.exercises.count)"])
      + StudentStrings.replacing(.todayWorkoutScreen019, values: ["\(sets)"])
  }
}

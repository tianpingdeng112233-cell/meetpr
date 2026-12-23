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
  func placement(of id: UUID, to date: Date, window: TrainingDateWindow?) -> TrainingDatePlacement {
    let ordered = days
    guard let window, let source = ordered.first(where: { $0.id == id }),
      source.state != .completed, date != source.day.date, date >= window.from
    else { return .unavailable }
    let home = TrainingSequenceLayout.monday(containing: source.day.date)
    guard date >= TrainingSequenceLayout.adding(days: -7, to: home),
      date < TrainingSequenceLayout.adding(days: 14, to: home),
      !ordered.contains(where: { $0.state == .completed && $0.day.date == date })
    else { return .unavailable }

    let occupied = Set(ordered.filter { $0.id != id }.map { $0.day.date })
    var free = date
    while occupied.contains(free) {
      free = TrainingSequenceLayout.adding(days: 1, to: free)
    }
    let movable = ordered.filter { $0.state != .completed }
    let dates = movable.map { $0.id == id ? free : $0.day.date }.sorted()
    var changes: [UUID: Date] = [:]
    for (item, target) in zip(movable, dates) where item.day.date != target {
      if let end = window.end, target > end { return .beyondPlan }
      changes[item.id] = target
    }
    return changes.isEmpty ? .unavailable : .move(changes)
  }

  func dropDates(for id: UUID, window: TrainingDateWindow?) -> [Date] {
    guard window != nil, let source = days.first(where: { $0.id == id && $0.state != .completed })
    else { return [] }
    let home = TrainingSequenceLayout.monday(containing: source.day.date)
    return (-7..<14).compactMap { offset in
      let date = TrainingSequenceLayout.adding(days: offset, to: home)
      guard case .move = placement(of: id, to: date, window: window) else { return nil }
      return date
    }
  }
}

enum TrainingSequenceLayout {
  static func monday(containing date: Date) -> Date {
    let calendar = PlanCalendarDayIdentity.utcCalendar
    let offset = (calendar.component(.weekday, from: date) + 5) % 7
    return adding(days: -offset, to: calendar.startOfDay(for: date))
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

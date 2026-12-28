import CoreModels
import Foundation
import Observation

/// Only a live edit has a week to return to. Never persist it with the date batch.
@MainActor struct WeekDateRollback {
  let id: UUID
  let origin: TrainingWeekPosition
  let originalDate: Date?
  var restore: ((TrainingWeekPosition) -> Void)?

  func apply(to workout: TodayWorkoutViewModel?, planID: UUID) {
    guard let restore, let workout, !workout.browsingPastPlan, !workout.isPreviewingPlan,
      let plan = workout.displayedPlan, plan.cycleID == planID
    else { return }
    guard let selected = origin.selectedDayID else { return restore(origin) }
    guard let day = plan.days.first(where: { $0.id == selected }) else {
      let page = TrainingSequenceLayout.page(
        days: plan.days, selectedDayID: nil, defaultDayID: workout.defaultDayID)
      return restore(TrainingWeekPosition(selectedDayID: page.currentSelection))
    }
    var position = origin
    if day.date != originalDate {
      position.monday = TrainingSequenceLayout.monday(containing: day.date)
    }
    restore(position)
  }
}

/// One provisional edit. Reset changes the baseline for subsequent picks, never the saved plan.
struct WeekDateChoice: Sendable {
  let sourceID: UUID
  var target: Date?
  var shiftRest = false
  var reset = false

  func placement(
    in page: TrainingSequencePage, window: TrainingDateWindow, restoredDates: [UUID: Date]? = nil
  ) -> TrainingDatePlacement {
    let restored = reset ? (restoredDates ?? page.resetDates) : [:]
    var moves = restored
    if let target {
      let result = page.placement(
        of: sourceID, to: target, window: window, shiftRest: shiftRest, baseline: restored)
      guard case .move(let changes) = result else { return result }
      moves.merge(changes) { _, new in new }
      for item in page.days where moves[item.id] == item.day.date {
        moves.removeValue(forKey: item.id)
      }
    }
    if moves.values.contains(where: { $0 < window.from }) { return .unavailable }
    if let end = window.end, moves.values.contains(where: { $0 > end }) { return .beyondPlan }
    return .move(moves)
  }
}

@MainActor @Observable
final class WeekDateCalendar {
  let planID: UUID
  private(set) var page: TrainingSequencePage
  let source: TrainingSequenceDay
  private(set) var window: TrainingDateWindow
  let today: Date
  private(set) var weeks: [Date]
  let pressedColumn: Int
  let position: TrainingWeekPosition
  let allowSelection: Bool
  let didMove: (TrainingWeekPosition) -> Void
  private let preference: String
  private var restored: [UUID: Date]
  private(set) var choice: WeekDateChoice
  private(set) var moves: [UUID: Date] = [:]
  var warning: UUID?

  init(
    planID: UUID, page: TrainingSequencePage, source: TrainingSequenceDay,
    window: TrainingDateWindow, studentID: UUID, today: Date, pressed: Date,
    position: TrainingWeekPosition, allowSelection: Bool,
    didMove: @escaping (TrainingWeekPosition) -> Void
  ) {
    self.planID = planID
    self.page = page
    self.source = source
    self.window = window
    self.today = today
    pressedColumn = TrainingSequenceLayout.distance(
      from: TrainingSequenceLayout.monday(containing: pressed), to: pressed)
    self.weeks = page.calendarWeeks(for: source.day.date, start: window.from, today: today)
    self.position = position
    self.allowSelection = allowSelection
    self.didMove = didMove
    restored = page.resetDates
    let key = "meetpr.student_date_calendar.shift.\(studentID)"
    preference = key
    choice = WeekDateChoice(sourceID: source.id, shiftRest: UserDefaults.standard.bool(forKey: key))
  }

  var code: String { "W\(source.day.weekNumber)D\(source.dayNumber)" }

  func title(locale: Locale) -> String {
    if selected == source.day.date {
      return code + " " + WeekDateText.label(source.day.date, locale: locale)
    }
    return code + " " + WeekDateText.monthDay(source.day.date, locale: locale)
      + " → " + WeekDateText.label(selected, locale: locale)
  }

  var shiftRest: Bool { choice.shiftRest }
  var canReset: Bool { moves != restored }
  var selected: Date { moves[source.id] ?? source.day.date }
  private var origin: Date {
    choice.reset ? restored[source.id] ?? source.day.date : source.day.date
  }

  func placement(on date: Date) -> TrainingDatePlacement {
    var candidate = choice
    candidate.target = date == origin ? nil : date
    return candidate.placement(in: page, window: window, restoredDates: restored)
  }

  func choose(_ date: Date) {
    switch placement(on: date) {
    case .move(let result):
      warning = nil
      choice.target = date == origin ? nil : date
      moves = result
    case .beyondPlan: warning = UUID()
    case .unavailable: break
    }
  }

  func reset() {
    var candidate = choice
    candidate.target = nil
    candidate.reset = true
    guard
      case .move(let result) = candidate.placement(
        in: page, window: window, restoredDates: restored)
    else {
      warning = UUID()
      return
    }
    warning = nil
    choice = candidate
    moves = result
  }

  func refresh(days: [StudentPlanDay], window: TrainingDateWindow) {
    page = TrainingSequenceLayout.page(
      days: days, selectedDayID: position.selectedDayID, monday: page.monday)
    self.window = window
    weeks = page.calendarWeeks(for: source.day.date, start: window.from, today: today)
    restored = page.resetDates
    let result = choice.placement(in: page, window: window, restoredDates: restored)
    if case .move(let changes) = result {
      moves = changes
    } else {
      choice.target = nil
      if result == .beyondPlan { warning = UUID() }
      if case .move(let baseline) = choice.placement(
        in: page, window: window, restoredDates: restored)
      {
        moves = baseline
      } else {
        choice.reset = false
        moves = [:]
      }
    }
  }

  func setShiftRest(_ value: Bool) {
    UserDefaults.standard.set(value, forKey: preference)
    choice.shiftRest = value
    guard let target = choice.target else { return }
    if case .move(let result) = placement(on: target) {
      moves = result
      warning = nil
    } else {
      choice.target = nil
      moves = choice.reset ? restored : [:]
      warning = UUID()
    }
  }
}

extension TodayWorkoutViewModel {
  func openDateCalendar(
    on date: Date, position: TrainingWeekPosition, allowSelection: Bool = true,
    didMove: @escaping (TrainingWeekPosition) -> Void
  ) {
    guard !isPreviewingPlan, !browsingPastPlan, let plan = displayedPlan,
      let window = plan.dateWindow, let weekDates, weekDates.calendar == nil,
      !weekDates.isSaving(planID: plan.cycleID)
    else { return }
    let page = TrainingSequenceLayout.page(
      days: plan.days, selectedDayID: position.selectedDayID,
      monday: position.monday, defaultDayID: defaultDayID)
    guard let source = page.calendarSource(on: date) else { return }
    let today = PlanCalendarDayIdentity.planDate(
      matching: .now, selectedCalendar: WorkoutDatePolicy.deviceCalendar)
    weekDates.workout = self
    weekDates.setPressing(true)
    weekDates.calendar = WeekDateCalendar(
      planID: plan.cycleID, page: page, source: source, window: window,
      studentID: weekDates.studentID, today: today ?? source.day.date, pressed: date,
      position: position, allowSelection: allowSelection, didMove: didMove)
  }
}

extension WeekDateSession {
  func confirmCalendar() {
    validateCalendar()
    guard let calendar, !calendar.moves.isEmpty, let workout else { return }
    defer { cancelCalendar() }
    if let position = workout.moveTrainingDay(
      calendar.choice, position: calendar.position, allowSelection: calendar.allowSelection)
    {
      calendar.didMove(position)
    }
  }
}

extension TodayWorkoutViewModel {
  @discardableResult
  func moveTrainingDay(
    _ id: UUID, to target: Date, position: TrainingWeekPosition = TrainingWeekPosition(),
    allowSelection: Bool = true
  ) -> TrainingWeekPosition? {
    moveTrainingDay(
      WeekDateChoice(sourceID: id, target: target), position: position,
      allowSelection: allowSelection)
  }

  func moveTrainingDay(
    _ choice: WeekDateChoice, position: TrainingWeekPosition, allowSelection: Bool
  ) -> TrainingWeekPosition? {
    let id = choice.sourceID
    guard !isPreviewingPlan, !browsingPastPlan, let planProjection, let weekDates else {
      return nil
    }
    weekDates.workout = self
    guard weekDates.move(choice, in: planProjection, position: position),
      let held = weekDates.preview(planProjection).days.first(where: { $0.id == id })
    else { return nil }
    return TrainingWeekPosition(
      selectedDayID: allowSelection && canBrowsePlan ? id : position.selectedDayID,
      monday: TrainingSequenceLayout.monday(containing: held.date))
  }
}

import CoreModels
import Foundation
import Testing

@testable import StudentKit

@Suite struct TrainingWeekCalendarTests {
  @Test func selectedWorkoutLandsOnTodayDespiteLateCompletion() throws {
    let days = try calendarDays([
      "2026-12-16", "2026-12-18", "2026-12-19", "2026-12-23", "2026-12-25",
      "2026-12-26", "2026-12-30", "2027-01-01", "2027-01-02",
    ])
    let yesterday = try calendarDays(["2026-12-27"])[0]
    let done = yesterday.replacingCompletion(completedAt: yesterday.date, source: "manual")
    let page = TrainingSequenceLayout.page(days: [done] + days, selectedDayID: nil)
    let window = TrainingDateWindow(from: days[0].date, to: nil)
    let expected = try calendarDays([
      "2026-12-28", "2026-12-29", "2026-12-30", "2026-12-31", "2027-01-01",
      "2027-01-02", "2027-01-03", "2027-01-04", "2027-01-05",
    ])
    let result = page.placement(of: days[0].id, to: expected[0].date, window: window)
    #expect(
      result == .move(Dictionary(uniqueKeysWithValues: zip(days.map(\.id), expected.map(\.date)))))
    let shifted = try calendarDays([
      "2026-12-28", "2026-12-30", "2026-12-31", "2027-01-04", "2027-01-06",
      "2027-01-07", "2027-01-11", "2027-01-13", "2027-01-14",
    ])
    let all = page.placement(of: days[0].id, to: expected[0].date, window: window, shiftRest: true)
    #expect(
      all == .move(Dictionary(uniqueKeysWithValues: zip(days.map(\.id), shifted.map(\.date)))))
  }

  @Test func shiftPreservesIntervalsUnlessItWouldHitACompletedDayOrReverseOrder() throws {
    let days = try calendarDays(["2026-12-22", "2026-12-23", "2026-12-24", "2026-12-26"])
    let done = days[3].replacingCompletion(completedAt: days[3].date, source: "manual")
    let page = TrainingSequenceLayout.page(days: days.prefix(3) + [done], selectedDayID: nil)
    let targets = try calendarDays(["2026-12-25", "2026-12-27", "2026-12-28"])
    let window = TrainingDateWindow(from: days[0].date, to: nil)
    let result = page.placement(
      of: days[0].id, to: targets[0].date, window: window, shiftRest: true)
    #expect(
      result == .move(Dictionary(uniqueKeysWithValues: zip(days.map(\.id), targets.map(\.date)))))
  }

  @Test func calendarSpansScreenAndSourceButDoesNotExpandToLongPlanEnd() throws {
    let days = try calendarDays(["2026-12-16", "2027-03-24"])
    let page = TrainingSequenceLayout.page(days: days, selectedDayID: days[0].id)
    let bounds = try calendarDays(["2026-12-09", "2026-12-28", "2026-12-07", "2027-01-18"])
    let weeks = page.calendarWeeks(for: days[0].date, start: bounds[0].date, today: bounds[1].date)
    #expect(weeks.first == bounds[2].date)
    #expect(weeks.last == bounds[3].date)
    #expect(weeks.count == 7)
    let far = page.calendarWeeks(for: days[1].date, start: bounds[0].date, today: bounds[1].date)
    let endpoints = try calendarDays(["2027-03-22", "2027-03-01", "2027-04-19"])
    #expect(far.last == endpoints[0].date)
    let future = TrainingSequenceLayout.page(days: days, selectedDayID: days[1].id)
    let later = future.calendarWeeks(
      for: days[1].date, start: bounds[0].date, today: bounds[1].date)
    #expect(later.first == endpoints[1].date)
    #expect(later.last == endpoints[2].date)
    let past = future.calendarWeeks(for: days[0].date, start: bounds[0].date, today: bounds[1].date)
    #expect(past.first == page.monday)
  }

  @Test func fourTrainingDaysIncludeRestDaysAtTheirCalendarPositions() throws {
    let days = try calendarDays(["2026-10-05", "2026-10-07", "2026-10-09", "2026-10-10"])
    let page = TrainingSequenceLayout.page(days: days.reversed(), selectedDayID: days[2].id)
    let cells = page.calendarCells

    #expect(cells.count == 7)
    #expect(cells.map { $0.trainingDay?.dayNumber } == [1, nil, 2, nil, 3, 4, nil])
    #expect(
      cells.map { $0.trainingDay?.state } == [
        .current, nil, .upcoming, nil,
        .upcoming, .upcoming, nil,
      ])
    #expect(cells.filter { $0.trainingDay?.isSelected == true }.map(\.id) == [cells[4].id])
    #expect(
      cells.map { $0.date.formatted(.iso8601.year().month().day().dateSeparator(.dash)) }
        == [
          "2026-10-05", "2026-10-06", "2026-10-07", "2026-10-08", "2026-10-09",
          "2026-10-10", "2026-10-11",
        ])
  }

  @Test func shiftedRecommendationOpensOnItsOwnMondayAndKeepsSevenCells() throws {
    let days = try calendarDays(["2026-10-28", "2026-10-30"])
    let shifted = StudentPlanDay(
      id: days[1].id, weekNumber: 1, dayOfWeek: 2, sortOrder: 0,
      date: days[1].scheduledDate,
      shiftedToDate: try Date("2026-11-05T00:00:00Z", strategy: .iso8601), exercises: [])
    let page = TrainingSequenceLayout.page(days: [days[0], shifted], selectedDayID: shifted.id)
    let cells = page.calendarCells
    #expect(cells.count == 7)
    #expect(cells.map { $0.trainingDay?.dayNumber } == [nil, nil, nil, 2, nil, nil, nil])
    #expect(cells[3].date == shifted.date)
    #expect(cells[3].trainingDay?.isSelected == true)
    #expect(page.currentSelection == days[0].id)
    #expect(page.adjacentMonday(forward: false) != nil)
  }

  @Test func sevenTrainingDaysHaveNoRestCellsAndKeepCompletedProgress() throws {
    let days = try calendarDays([
      "2026-12-28", "2026-12-29", "2026-12-30", "2026-12-31", "2027-01-01",
      "2027-01-02", "2027-01-03",
    ]).map { $0.replacingCompletion(completedAt: $0.date, source: "manual") }
    let page = TrainingSequenceLayout.page(days: days, selectedDayID: nil)
    let week = try #require(page.visibleWeek)
    let cells = page.calendarCells

    #expect(cells.count == 7)
    #expect(cells.map { $0.trainingDay?.dayNumber } == [1, 2, 3, 4, 5, 6, 7])
    #expect(cells.allSatisfy { $0.trainingDay?.state == .completed })
    #expect(cells.map(\.date) == days.map(\.date))
    #expect(cells.last?.trainingDay?.isSelected == true)
    #expect(week.completedCount == 7)
  }

  @Test func behindUsesRecommendationAndGymDay() throws {
    let day = try calendarDays(["2026-09-21"])[0]
    let calendar = PlanCalendarDayIdentity.utcCalendar
    let today = try Date("2026-10-09T00:00:00Z", strategy: .iso8601)
    #expect(TrainingSequenceLayout.isBehind(day, today: today, calendar: calendar))
    #expect(TrainingSequenceLayout.daysBehind(days: [day], today: today, calendar: calendar) == 18)
    #expect(!TrainingSequenceLayout.isBehind(day, today: day.date, calendar: calendar))
    let completed = day.replacingCompletion(completedAt: today, source: "manual")
    #expect(!TrainingSequenceLayout.isBehind(completed, today: today, calendar: calendar))
    #expect(
      TrainingSequenceLayout.daysBehind(days: [completed], today: today, calendar: calendar) == 0)
    let shifted = StudentPlanDay(
      id: day.id, weekNumber: 1, dayOfWeek: 1, sortOrder: 0,
      date: day.scheduledDate, shiftedToDate: today, exercises: [])
    #expect(!TrainingSequenceLayout.isBehind(shifted, today: today, calendar: calendar))
    #expect(
      TrainingSequenceLayout.daysBehind(days: [shifted], today: today, calendar: calendar) == 0)
    let early = try Date("2026-09-22T03:59:00Z", strategy: .iso8601)
    let boundary = try Date("2026-09-22T04:00:00Z", strategy: .iso8601)
    #expect(
      TrainingSequenceLayout.daysBehind(
        days: [day],
        today: WorkoutDatePolicy.gymDayToday(now: early, calendar: calendar), calendar: calendar)
        == 0)
    #expect(
      TrainingSequenceLayout.daysBehind(
        days: [day],
        today: WorkoutDatePolicy.gymDayToday(now: boundary, calendar: calendar), calendar: calendar)
        == 1)
  }

  @Test func athleteMoveAnchorsOnEarliestCoachDateEvenOutOfOrder() throws {
    let dates = try calendarDays(["2026-12-21", "2026-12-23", "2026-12-25"]).map(\.date)
    let first = StudentPlanDay(
      id: UUID(), dayOfWeek: 1, date: dates[0], coachDate: dates[0], shiftedToDate: dates[2],
      exercises: [])
    let second = StudentPlanDay(
      id: UUID(), dayOfWeek: 2, date: dates[1], completedAt: dates[1], exercises: [])
    let page = TrainingSequenceLayout.page(days: [first, second], selectedDayID: first.id)
    #expect(page.calendarCells.first?.date == dates[0])
    #expect(page.vacatedCoachDates == [dates[0]])
    #expect(
      page.calendarCells.map { $0.trainingDay?.dayNumber } == [nil, nil, 2, nil, 1, nil, nil])
  }

  @Test func occupiedDayPushesOnlyThroughCollisionsAndSkipsCompletedDays() throws {
    let days = try calendarDays(["2026-12-22", "2026-12-23", "2026-12-24", "2026-12-25"])
    let done = days[2].replacingCompletion(completedAt: days[2].date, source: "manual")
    let page = TrainingSequenceLayout.page(
      days: [days[0], days[1], done, days[3]], selectedDayID: nil)
    let saturday = try Date("2026-12-26T00:00:00Z", strategy: .iso8601)
    let window = TrainingDateWindow(from: days[0].date, to: saturday)
    let moves = page.placement(of: days[0].id, to: days[1].date, window: window)
    #expect(
      moves == .move([days[0].id: days[1].date, days[1].id: days[3].date, days[3].id: saturday]))
    #expect(page.placement(of: days[0].id, to: done.date, window: window) == .unavailable)
    #expect(page.placement(of: done.id, to: saturday, window: window) == .unavailable)
    let limit = TrainingDateWindow(from: days[0].date, to: days[3].date)
    #expect(page.placement(of: days[0].id, to: days[1].date, window: limit) == .beyondPlan)
  }

  @Test func windowOnlyBoundsChangedDatesAndPreviousUnfinishedDayLimitsEarlierMoves() throws {
    let days = try calendarDays(["2026-12-22", "2026-12-23", "2026-12-29"])
    let page = TrainingSequenceLayout.page(days: days, selectedDayID: nil)
    let limit = try Date("2026-12-24T00:00:00Z", strategy: .iso8601)
    let window = TrainingDateWindow(from: days[0].date, to: limit)
    #expect(
      page.placement(of: days[0].id, to: days[1].date, window: window)
        == .move([days[0].id: days[1].date, days[1].id: limit]))
    #expect(page.placement(of: days[0].id, to: limit, window: window) == .beyondPlan)
    #expect(page.placement(of: days[0].id, to: days[2].date, window: window) == .beyondPlan)
    #expect(page.placement(of: days[1].id, to: days[0].date, window: window) == .unavailable)
    #expect(page.placement(of: days[0].id, to: limit, window: nil) == .unavailable)
    let early = try Date("2026-12-21T00:00:00Z", strategy: .iso8601)
    #expect(page.placement(of: days[0].id, to: early, window: window) == .unavailable)
    #expect(page.placement(of: days[2].id, to: limit, window: window) == .move([days[2].id: limit]))
  }
  private func calendarDays(_ dates: [String]) throws -> [StudentPlanDay] {
    try dates.enumerated().map { index, date in
      StudentPlanDay(
        id: UUID(), weekNumber: 1, dayOfWeek: index + 1, sortOrder: 0,
        date: try Date(date + "T00:00:00Z", strategy: .iso8601), exercises: [])
    }
  }
}

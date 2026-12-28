import CoreModels
import Foundation
import Testing

@testable import StudentKit

@Suite struct TrainingWeekCalendarTests {
  @MainActor @Test func dragSurvivesSundayDisappearingAfterArrowDwell() async throws {
    let dates = try calendarDays(["2026-12-21", "2026-12-27", "2026-12-28"]).map(\.date)
    let previousMonday = try Date("2026-12-14T00:00:00Z", strategy: .iso8601)
    let drag = WeekDateDrag()
    let strip = CGSize(width: 375, height: 64)
    let leftEdge = CGPoint(x: 15, y: 364)
    drag.lift(source: dates[1], targets: [previousMonday, dates[2]])
    drag.track(CGPoint(x: 365, y: -300), strip: strip)
    #expect(drag.monday == dates[0])
    // The whole suite shares one main actor, so a turn can wait many seconds for its slot.
    try await waitUntilOnMain(timeoutMilliseconds: 30_000) { drag.monday == dates[2] }
    #expect(drag.monday == dates[2])
    #expect(drag.source == dates[1])
    #expect(drag.canTurn(-1))
    #expect(!drag.canTurn(1))
    #expect(drag.over == nil)
    drag.track(CGPoint(x: 59, y: 364), strip: strip)
    #expect(drag.over == dates[2])
    drag.track(leftEdge, strip: strip)
    try await waitUntilOnMain(timeoutMilliseconds: 30_000) { drag.monday == dates[0] }
    #expect(drag.monday == dates[0])
    #expect(drag.source == dates[1])
    #expect(drag.over == nil)

    // Another week is available. Staying on the same arrow must not arm a second turn.
    #expect(drag.canTurn(-1))
    let feedback = drag.feedback
    drag.track(CGPoint(x: 15, y: 42), strip: strip)
    #expect(drag.charging == nil)
    try await Task.sleep(for: .milliseconds(600))
    #expect(drag.monday == dates[0])
    #expect(drag.feedback == feedback)
    #expect(drag.charging == nil)
    drag.clear()
    #expect(drag.monday == nil)
  }

  @MainActor @Test func releaseCancelsOnlyQuickVerticalSwipesAndReturnsToSource() throws {
    let days = try calendarDays(["2026-12-21", "2026-12-22"])
    let page = TrainingSequenceLayout.page(days: [days[0]], selectedDayID: nil)
    let item = page.days[0]
    let window = TrainingDateWindow(from: days[0].date, to: days[1].date)
    var moves: [Date] = []
    let editing = WeekDateEditing(
      page: page, window: window, move: { _, date in moves.append(date) }, setPressing: { _ in },
      blocked: { Issue.record("Unexpected next-plan warning") })
    let drag = WeekDateDrag()
    let strip = CGSize(width: 375, height: 64)
    let start = days[0].date
    func release(x: CGFloat, vertical: CGFloat, after seconds: TimeInterval) {
      drag.lift(source: start, targets: page.dropDates(for: item.id, window: window), at: start)
      drag.track(CGPoint(x: 103, y: 364), strip: strip)
      #expect(drag.over == days[1].date)
      drag.track(CGPoint(x: x, y: 32 + vertical), strip: strip)
      drag.finish(
        at: start.addingTimeInterval(seconds), translation: CGSize(width: x - 61, height: vertical),
        item: item, editing: editing, select: { Issue.record("Unexpected tap") })
    }
    release(x: 103, vertical: -332, after: 0.299)
    release(x: 366, vertical: 400, after: 0.2)
    release(x: 61, vertical: 332, after: 0.5)
    #expect(moves.isEmpty)
    release(x: 103, vertical: 332, after: 0.3)
    release(x: 103, vertical: -332, after: 0.6)
    release(x: 103, vertical: 42, after: 0.1)
    #expect(moves == [days[1].date, days[1].date, days[1].date])
  }

  @Test func dragPageShowsNextMondayWithoutChangingSelection() throws {
    let days = try calendarDays(["2026-12-27", "2026-12-30"])
    let page = TrainingSequenceLayout.page(days: days, selectedDayID: days[0].id)
    let monday = try Date("2026-12-28T00:00:00Z", strategy: .iso8601)
    let cells = page.cells(on: monday)
    #expect(cells.count == 7)
    #expect(cells.first?.date == monday)
    #expect(cells[2].trainingDay?.id == days[1].id)
    #expect(!cells.contains { $0.trainingDay?.isSelected == true })
    #expect(page.visibleWeek?.days.first?.isSelected == true)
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

  @Test func occupiedOrEmptyDropKeepsOrderAcrossPlanWeeks() throws {
    let days = try calendarDays(["2026-12-22", "2026-12-23", "2026-12-25"])
    let next = StudentPlanDay(id: days[1].id, weekNumber: 2, date: days[1].date, exercises: [])
    let page = TrainingSequenceLayout.page(days: [next, days[0]], selectedDayID: nil)
    let thursday = try Date("2026-12-24T00:00:00Z", strategy: .iso8601)
    let window = TrainingDateWindow(from: days[0].date, to: thursday)
    let moved = [days[0].id: next.date, next.id: thursday]
    for target in [next.date, thursday] {
      #expect(page.placement(of: days[0].id, to: target, window: window) == .move(moved))
    }
    #expect(page.dropDates(for: days[0].id, window: window) == [next.date, thursday])
    #expect(page.dropDates(for: days[0].id, window: nil).isEmpty)
    #expect(page.placement(of: next.id, to: days[0].date, window: window) == .unavailable)
  }

  @Test func windowOnlyBoundsTheDatesThatChange() throws {
    let days = try calendarDays(["2026-12-22", "2026-12-23", "2026-12-29"])
    let page = TrainingSequenceLayout.page(days: days, selectedDayID: nil)
    let limit = try Date("2026-12-24T00:00:00Z", strategy: .iso8601)
    let window = TrainingDateWindow(from: days[0].date, to: limit)
    #expect(page.dropDates(for: days[0].id, window: window) == [days[1].date, limit])
    #expect(
      page.placement(of: days[0].id, to: days[1].date, window: window)
        == .move([days[0].id: days[1].date, days[1].id: limit]))
    #expect(page.placement(of: days[0].id, to: days[2].date, window: window) == .beyondPlan)
  }

  @MainActor @Test func dragPreviewPushesThroughCompletedAndStopsAtNextPlan() throws {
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
    #expect(page.dropDates(for: done.id, window: window).isEmpty)
    let limit = TrainingDateWindow(from: days[0].date, to: days[3].date)
    #expect(page.placement(of: days[0].id, to: days[1].date, window: limit) == .beyondPlan)
    let drag = WeekDateDrag()
    let editing = WeekDateEditing(
      page: page, window: window, move: { _, _ in }, setPressing: { _ in }, blocked: {})
    drag.lift(source: days[0].date, targets: page.dropDates(for: days[0].id, window: window))
    drag.track(CGPoint(x: 145, y: -300), strip: CGSize(width: 375, height: 64))
    #expect(editing.previewDates(for: drag).contains(saturday))
    #expect(!drag.canTurn(-1))
    #expect(!drag.canTurn(1))
    drag.track(CGPoint(x: 366, y: 364), strip: CGSize(width: 375, height: 64))
    #expect(drag.blockedByNextPlan(item: page.days[0], editing: editing))
  }

  @Test func datesIncludePreviousAndNextButNotTwoWeeksAway() throws {
    let days = try calendarDays(["2026-12-27"])
    let page = TrainingSequenceLayout.page(days: days, selectedDayID: nil)
    let start = try Date("2026-12-01T00:00:00Z", strategy: .iso8601)
    let targets = page.dropDates(for: days[0].id, window: .init(from: start, to: nil))
    let first = try Date("2026-12-14T00:00:00Z", strategy: .iso8601)
    let last = try Date("2027-01-03T00:00:00Z", strategy: .iso8601)
    #expect(targets.first == first)
    #expect(targets.last == last)
    #expect(targets.count == 20)
  }

  private func calendarDays(_ dates: [String]) throws -> [StudentPlanDay] {
    try dates.enumerated().map { index, date in
      StudentPlanDay(
        id: UUID(), weekNumber: 1, dayOfWeek: index + 1, sortOrder: 0,
        date: try Date(date + "T00:00:00Z", strategy: .iso8601), exercises: [])
    }
  }
}

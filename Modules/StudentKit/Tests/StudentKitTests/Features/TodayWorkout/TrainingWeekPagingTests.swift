import CoreModels
import Foundation
import Testing

@testable import StudentKit

@Suite struct TrainingWeekPagingTests {
  @Test func defaultPageSelectsCursorAndKeepsCompletedWeeksAvailable() throws {
    let days = pagingDays()
    let page = TrainingSequenceLayout.page(days: days, selectedDayID: nil)

    #expect(page.weeks.map(\.weekNumber) == [1, 2, 4])
    #expect(page.currentWeekNumber == 2)
    let week = try #require(page.visibleWeek)
    #expect(week.weekNumber == 2)
    #expect(week.days.map(\.dayNumber) == [1, 2, 3])
    #expect(week.days.map(\.state) == [.completed, .current, .upcoming])
    #expect(week.days.map(\.isSelected) == [false, true, false])
  }

  @Test func calendarPagingCanStopInAnEmptyWeekAndReturnToCursor() throws {
    let days = pagingDays()
    let current = TrainingSequenceLayout.page(days: days, selectedDayID: nil)
    let past = try #require(current.adjacentMonday(forward: false))
    #expect(current.selection(on: past) == days[0].id)
    let blank = try #require(current.adjacentMonday(forward: true))
    #expect(current.selection(on: blank) == nil)
    let page = TrainingSequenceLayout.page(days: days, selectedDayID: days[2].id, monday: blank)
    #expect(page.calendarCells.allSatisfy { $0.trainingDay == nil })
    #expect(page.visibleWeek?.weekNumber == 2)
    #expect(page.monday == blank)
    let back = try #require(page.adjacentMonday(forward: false))
    #expect(page.selection(on: back) == days[2].id)
    let future = try #require(page.adjacentMonday(forward: true))
    #expect(page.selection(on: future) == days[4].id)
  }

  @Test func wednesdayPlanSharesOneRowAcrossTwoPlanWeeks() throws {
    let days = pagingDays()
    let tuesday = days[1].date
    let prior = StudentPlanDay(
      id: UUID(), weekNumber: 1, dayOfWeek: 7, date: tuesday, exercises: [])
    let mixed = [prior, days[2], days[3], days[4]]
    let page = TrainingSequenceLayout.page(days: mixed, selectedDayID: days[2].id)
    #expect(page.calendarCells.compactMap { $0.trainingDay?.day.weekNumber } == [1, 2, 2])
    #expect(page.visibleWeek?.weekNumber == 2)
    let monday = try #require(page.monday)
    #expect(page.selection(on: monday) == prior.id)
  }

  @Test func selectingAnotherDayKeepsCursorMarkerAndWeekProgress() throws {
    let days = pagingDays()
    let page = TrainingSequenceLayout.page(days: days, selectedDayID: days[3].id)
    let week = try #require(page.visibleWeek)
    #expect(week.days.map(\.isSelected) == [false, false, true])
    #expect(week.days.map(\.state) == [.completed, .current, .upcoming])
    #expect(week.state == .current)
    #expect(week.completedCount == 1)
    #expect(page.weeks.first?.state == .completed)
    #expect(page.weeks.last?.state == .upcoming)
    #expect(page.showsWeekIndicators)
  }

  @Test func emptyCompletedAndReplacedPlansHaveSafeSelections() {
    let empty = TrainingSequenceLayout.page(days: [], selectedDayID: UUID())
    #expect(empty.visibleWeek == nil)
    #expect(empty.currentSelection == nil)
    #expect(
      empty.adjacentMonday(forward: false) == nil && empty.adjacentMonday(forward: true) == nil)
    #expect(!empty.showsWeekIndicators)

    let days = pagingDays()
    let replaced = TrainingSequenceLayout.page(days: days, selectedDayID: UUID())
    #expect(replaced.visibleWeek?.weekNumber == 2)
    let completed = days.map { $0.replacingCompletion(completedAt: $0.date, source: "manual") }
    let final = TrainingSequenceLayout.page(days: completed, selectedDayID: nil)
    #expect(final.visibleWeek?.weekNumber == 4)
    #expect(final.visibleWeek?.state == .completed)
    #expect(final.currentSelection == days[4].id)
    #expect(final.adjacentMonday(forward: true) == nil)
  }

  @Test func singleWeekHasNoArrowsAndLongPlansHideIndicators() {
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let days = (1...9).map { week in
      StudentPlanDay(
        id: UUID(), weekNumber: week, dayOfWeek: 2, sortOrder: 0, date: date, exercises: [])
    }
    let single = TrainingSequenceLayout.page(days: [days[0]], selectedDayID: nil)
    #expect(
      single.adjacentMonday(forward: false) == nil && single.adjacentMonday(forward: true) == nil)
    #expect(single.showsWeekIndicators)
    #expect(
      TrainingSequenceLayout.page(days: Array(days.prefix(8)), selectedDayID: nil)
        .showsWeekIndicators)
    #expect(!TrainingSequenceLayout.page(days: days, selectedDayID: nil).showsWeekIndicators)
  }

  @Test func completingCursorMovesDefaultSelectionToNextWeek() {
    let days = pagingDays()
    let updated = days.map { day in
      day.weekNumber == 2 ? day.replacingCompletion(completedAt: day.date, source: "manual") : day
    }
    let page = TrainingSequenceLayout.page(days: updated, selectedDayID: nil)
    #expect(page.visibleWeek?.weekNumber == 4)
    #expect(page.currentSelection == days[4].id)
  }

  private func pagingDays() -> [StudentPlanDay] {
    let date = Date(timeIntervalSince1970: 1_797_811_200)  // 2026-12-21 UTC
    let dates = [1, 8, 10, 12, 27].map { date.addingTimeInterval(Double($0 * 86_400)) }
    return [
      StudentPlanDay(
        id: UUID(), weekNumber: 1, dayOfWeek: 2, sortOrder: 0, date: dates[0],
        completedAt: date, completionSource: "manual", exercises: []),
      StudentPlanDay(
        id: UUID(), weekNumber: 2, dayOfWeek: 2, sortOrder: 0, date: dates[1],
        completedAt: date, completionSource: "manual", exercises: []),
      StudentPlanDay(
        id: UUID(), weekNumber: 2, dayOfWeek: 4, sortOrder: 0, date: dates[2], exercises: []),
      StudentPlanDay(
        id: UUID(), weekNumber: 2, dayOfWeek: 6, sortOrder: 0, date: dates[3], exercises: []),
      StudentPlanDay(
        id: UUID(), weekNumber: 4, dayOfWeek: 7, sortOrder: 0, date: dates[4], exercises: []),
    ]
  }
}

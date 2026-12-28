import Foundation
import Testing

@testable import StudentKit

struct WorkoutCalendarTests {
  private var calendar: Calendar {
    var value = Calendar(identifier: .gregorian)
    value.timeZone = .gmt
    return value
  }

  private func day(_ year: Int, _ month: Int, _ day: Int = 1) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? .distantPast
  }

  @Test func monthBoundariesAreInclusiveAndWeeksStartOnMonday() {
    let range = WorkoutCalendarRange(day(2026, 12, 5)...day(2027, 2, 4), calendar: calendar)
    #expect(range.months == [day(2026, 12), day(2027, 1), day(2027, 2)])
    #expect(range.select(year: 2026, month: 11) == nil)
    #expect(range.select(year: 2027, month: 3) == nil)
    #expect(range.select(year: 2027, month: 1) == day(2027, 1))
    #expect(range.shift(day(2027, 1), by: -1) == day(2026, 12))
    #expect(range.shift(day(2027, 2), by: 1) == nil)
    let weeks = range.weeks(in: day(2026, 12))
    #expect(weeks.count == 5)
    #expect(weeks.first?.leading == 1)
    #expect(weeks.last?.days.last == day(2026, 12, 31))
    #expect(range.weeks(in: day(2027, 1)).first?.leading == 4)
  }
  @Test func pinchKeepsTheTouchedWeekTopEvenWhenSurroundingRowsGrow() throws {
    let start = day(2026, 12, 21)
    let viewport = WorkoutViewport(
      weeks: [
        day(2026, 12, 14): -36...133, start: 133...330, day(2026, 12, 28): 330...480,
      ], height: 500)
    let anchor = try #require(viewport.anchor(at: 290))
    #expect(anchor.week == start)
    #expect(anchor.top == 133)
    #expect(anchor.offset(afterLayoutAt: 318, currentOffset: 700) == 885)
    #expect(WorkoutCalendarMode.names.pinch(1.3) == .moves)
    #expect(WorkoutCalendarMode.moves.pinch(1.4) == .detail)
    #expect(WorkoutCalendarMode.detail.pinch(0.7) == .moves)
    #expect(WorkoutCalendarMode.moves.pinch(1.03) == .moves)
    #expect(WorkoutCalendarMode.list.pinch(0.5) == .list)
  }
  @Test func todayButtonTracksDayNumberRatherThanBottomOfTallWeek() {
    let today = day(2026, 12, 21)
    let viewport = WorkoutViewport(weeks: [today: -60...234], height: 400)
    #expect(viewport.showToday(week: today))
    #expect(viewport.showToday(week: day(2026, 12, 14)))
    #expect(!WorkoutViewport(weeks: [today: 10...420], height: 400).showToday(week: today))
    #expect(WorkoutViewport(weeks: [today: 390...500], height: 400).showToday(week: today))
  }
  @Test func listDefaultsToClosestWorkoutInMonthIgnoringFutureDaysThisMonth() {
    let range = WorkoutCalendarRange(day(2026, 11)...day(2027, 2), calendar: calendar)
    let dates: Set<Date> = [
      day(2026, 11, 1), day(2026, 11, 28), day(2026, 12, 25), day(2026, 12, 28),
      day(2027, 1, 3), day(2027, 1, 4),
    ]
    func selected(_ month: Date, today: Date = day(2026, 12, 27)) -> Date {
      range.selection(in: month, today: today, workouts: dates)
    }
    #expect(selected(day(2026, 11)) == day(2026, 11, 28))
    #expect(selected(day(2026, 12)) == day(2026, 12, 25))
    #expect(selected(day(2026, 12), today: day(2026, 12, 28)) == day(2026, 12, 28))
    #expect(selected(day(2027, 1)) == day(2027, 1, 3))
    #expect(selected(day(2027, 2)) == day(2027, 2))
  }

  @Test func threeYearsIncludeLeapDayAndPreserveSplitWeekTargets() throws {
    typealias Day = WorkoutCalendarDay<Int>
    let leapDay = day(2024, 2, 29)
    let days: [Date: Day] = [
      leapDay: Day(
        entries: [
          .label("A", style: .filled, target: 1),
          .label("B", style: .green, target: 2),
        ], target: 3),
      day(2024, 3): Day(entries: [.jump("29", target: 1, spoken: "A")]),
    ]
    let data = WorkoutCalendarData(
      range: day(2023, 1)...day(2025, 12), days: days, today: leapDay, calendar: calendar)
    #expect(data.weeks.flatMap(\.days).count == 1_096)
    #expect(data.initialMonth == day(2024, 2))
    #expect(data.todayWeek == day(2024, 2, 26))
    #expect(data.workouts == [leapDay])
    #expect(data.days[leapDay]?.entries.map(\.accessibilityLabel) == ["A", "B"])
    #expect(data.days[leapDay]?.target == 3)
  }
}

#if canImport(SwiftUI)
  import SwiftUI

  @MainActor @Test func listWeekLeavesSpaceForCallerContent() throws {
    let today = Date.now
    let data = WorkoutCalendarData<String>(range: today...today, days: [:])
    let week = try #require(data.weeks.first)
    let row = WorkoutWeekView(data: data, week: week, mode: .list, onTap: { _ in })
    let renderer = ImageRenderer(content: row)
    renderer.proposedSize = ProposedViewSize(width: 390, height: 300)
    let image = try #require(renderer.cgImage)
    #expect(image.height == 51)
  }

  /// Three labels in one day, so that a wrapped name makes the whole week taller.
  @MainActor private func weekHeight(_ name: String, width: CGFloat) throws -> Int {
    let today = Date.now
    let styles: [WorkoutCalendarDay<String>.Style] = [.filled, .outline, .green]
    let entries = styles.map {
      WorkoutCalendarDay<String>.Entry.label(
        name, style: $0, moves: [], target: name, spoken: name)
    }
    let key = Calendar.current.startOfDay(for: today)
    let data = WorkoutCalendarData<String>(
      range: today...today, days: [key: .init(entries: entries)])
    let week = try #require(data.weeks.first { $0.days.contains(key) })
    let row = WorkoutWeekView(data: data, week: week, mode: .names, onTap: { _ in })
    let renderer = ImageRenderer(content: row)
    renderer.proposedSize = ProposedViewSize(width: width, height: 600)
    return try #require(renderer.cgImage).height
  }

  @MainActor @Test(arguments: [360, 390, 430] as [CGFloat])
  func fiveCharacterNameKeepsToOneLine(width: CGFloat) throws {
    let short = try weekHeight("W4D3", width: width)
    #expect(short > 99)
    #expect(try weekHeight("深蹲卧推日", width: width) == short)
    #expect(try weekHeight("深蹲卧推辅助日", width: width) > short)
  }
#endif

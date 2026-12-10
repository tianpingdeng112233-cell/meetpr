import CoreModels
import Foundation
import Testing

@testable import StudentKit

@Suite struct TrainingWeekPresentationTests {
  @Test func cellsUseDatesOrBehindAndAccessibleSequenceCodes() throws {
    let today = try Date("2026-09-23T00:00:00Z", strategy: .iso8601)
    let date = try Date("2026-09-21T00:00:00Z", strategy: .iso8601)
    let day = StudentPlanDay(
      id: UUID(), weekNumber: 3, dayOfWeek: 1, sortOrder: 0,
      date: date, exercises: [])
    let item = TrainingSequenceDay(day: day, dayNumber: 1, state: .current, isSelected: true)
    let behind = TrainingWeekCellPresentation(
      cell: .training(item), today: today,
      locale: studentTestLocale, calendar: PlanCalendarDayIdentity.utcCalendar)
    #expect(
      behind.lines == [
        studentCopy("周一", traditional: "週一", english: "Mon"),
        studentCopy("已落后", traditional: "已落後", english: "Behind"),
      ])
    #expect(
      behind.accessibilityLabel
        == studentCopy(
          "W3D1, 周一，已落后", traditional: "W3D1, 週一，已落後", english: "W3D1, Mon, behind schedule"))
    #expect(behind.isBehind)
    let onTime = TrainingWeekCellPresentation(
      cell: .training(item), today: date,
      locale: studentTestLocale, calendar: PlanCalendarDayIdentity.utcCalendar)
    #expect(onTime.lines == [studentCopy("周一", traditional: "週一", english: "Mon"), "9/21"])
    #expect(
      onTime.accessibilityLabel
        == studentCopy("W3D1, 周一 9/21", traditional: "W3D1, 週一 9/21", english: "W3D1, Mon 9/21"))
    let completed = TrainingSequenceDay(
      day: day.replacingCompletion(completedAt: today, source: "manual"),
      dayNumber: 1, state: .completed, isSelected: false)
    #expect(
      TrainingWeekCellPresentation(
        cell: .training(completed), today: today,
        locale: studentTestLocale
      ).lines == [studentCopy("周一", traditional: "週一", english: "Mon"), "9/21"])
    let rest = TrainingWeekCellPresentation(
      cell: .rest(date), today: today,
      locale: studentTestLocale)
    #expect(
      rest.lines == [
        studentCopy("周一", traditional: "週一", english: "Mon"),
        studentCopy("休", traditional: "休", english: "Rest"),
      ])
    #expect(
      rest.accessibilityLabel
        == studentCopy("周一，休息日", traditional: "週一，休息日", english: "Mon, rest day"))
  }

  @Test func weekStatusUsesLocalizedPluralOnlyForCurrentWeek() {

    #expect(
      TrainingWeekStatusPresentation(state: .current, daysBehind: 0, locale: studentTestLocale).text
        == studentCopy("当前周", traditional: "當前週", english: "Current week"))
    #expect(
      TrainingWeekStatusPresentation(state: .current, daysBehind: 1, locale: studentTestLocale).text
        == studentCopy("已落后 1 天", traditional: "已落後 1 天", english: "1 day behind"))
    #expect(
      TrainingWeekStatusPresentation(state: .current, daysBehind: 18, locale: studentTestLocale)
        .text
        == studentCopy("已落后 18 天", traditional: "已落後 18 天", english: "18 days behind"))
    #expect(
      TrainingWeekStatusPresentation(state: .current, daysBehind: 123, locale: studentTestLocale)
        .accessibilityLabel
        == studentCopy("已落后 123 天", traditional: "已落後 123 天", english: "123 days behind schedule"))
    #expect(
      TrainingWeekStatusPresentation(state: .upcoming, daysBehind: 18, locale: studentTestLocale)
        .text
        == studentCopy("未开始", traditional: "未開始", english: "Upcoming"))
    #expect(
      TrainingWeekStatusPresentation(state: .completed, daysBehind: 18, locale: studentTestLocale)
        .text
        == studentCopy("已完成", traditional: "已完成", english: "Completed"))
  }
}

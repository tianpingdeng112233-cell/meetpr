import CoreModels
import DesignSystem
import Foundation
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

extension TodayWorkoutWeekDateTests {
  @Test func longPressThenChooseToggleAndConfirmBeforeAnimationFinishes() throws {
    let account = UUID()
    defer {
      try? FileManager.default.removeItem(at: directory)
      UserDefaults.standard.removeObject(forKey: "meetpr.student_date_calendar.shift.\(account)")
    }
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore())
    let session = WeekDateSession(studentID: account, plans: plans, directory: directory)
    let model = workout(session)
    var position = TrainingWeekPosition(selectedDayID: plan.days[2].id, monday: dates[0])
    let editing = WeekDateEditing(session: session) { date in
      model.openDateCalendar(on: date, position: position) { position = $0 }
    }
    let cell = Text("23").modifier(WeekDateCellInteraction(date: dates[2], editing: editing))
    let gesture = try cell.inspect().find(text: "23").simultaneousGesture(LongPressGesture.self)
    try gesture.callOnEnded(value: true)
    let calendar = try #require(session.calendar)
    #expect(calendar.source.id == plan.days[1].id)
    #expect(position.selectedDayID == plan.days[2].id)
    let view = WeekDateCalendarView(calendar: calendar, session: session)
    let confirm = try view.inspect().find(button: DesignSystemStrings.confirm)
    #expect(confirm.isDisabled())
    let target = try view.inspect().find(WeekDateButton.self) {
      try $0.actualView().date == dates[3]
    }
    try target.find(ViewType.Button.self).tap()
    try view.inspect().find(ViewType.Toggle.self).tap()
    #expect(calendar.shiftRest)
    try view.inspect().find(button: DesignSystemStrings.confirm).tap()
    #expect(session.calendar == nil)
    #expect(position.selectedDayID == plan.days[1].id)
    #expect(model.displayedPlan?.days.map(\.date) == [dates[0], dates[3], dates[5]])
    editing.open(dates[3])
    let reopened = WeekDateCalendarView(calendar: try #require(session.calendar), session: session)
    try reopened.inspect().find(button: StudentStrings.localized(.dateCalendarReset)).tap()
    try reopened.inspect().find(button: DesignSystemStrings.cancel).tap()
    #expect(session.calendar == nil && session.canUndo)
    #expect(model.displayedPlan?.days[1].date == dates[3])
  }

  @Test func introductionShowsNewCopyAndCanBeDismissed() throws {
    var dismissed = false
    let card = WeekDateIntro { dismissed = true }
    _ = try card.inspect().find(text: StudentStrings.localized(.dateCalendarTitle))
    _ = try card.inspect().find(text: StudentStrings.localized(.dateCalendarDetail))
    try card.inspect().find(button: StudentStrings.localized(.weekDatesOk)).tap()
    #expect(dismissed)
  }

  @Test func previewReschedulesOnlyChangedCirclesAndCapsDuration() {
    let timing = WeekDateTiming()
    let first = timing.interval(index: 0, count: 9, movesSource: true)
    #expect(first.lowerBound == 0 && first.upperBound == 0.38)
    let second = timing.interval(index: 1, count: 9, movesSource: true)
    #expect(abs(second.lowerBound - 0.37) < 0.001)
    let last = timing.interval(index: 99, count: 100, movesSource: true)
    #expect(last.upperBound + timing.landing <= 1.8)
    let immediate = WeekDateTiming(scale: 0).interval(index: 5, count: 8, movesSource: true)
    #expect(immediate == 0...0)
  }
}

extension TodayWorkoutWeekDateTests {
  @Test func outsideTapAndNetZeroResetLeaveNoMessageAndRecordingKeepsSelection() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
    session.coach = ActiveCoachContext(coachID: UUID(), coachDisplayName: "Chen")
    session.send = { _, _ in Issue.record("Cancelled edits must not send chat") }
    let model = workout(session)
    let initial = TrainingWeekPosition(selectedDayID: plan.days[2].id, monday: dates[0])
    var position = initial
    model.openDateCalendar(on: dates[2], position: initial) { position = $0 }
    let first = try #require(session.calendar)
    first.choose(dates[4])
    let view = WeekDateCalendarView(calendar: first, session: session, timing: .init(scale: 0))
    try view.inspect().zStack().button(0).tap()
    #expect(session.calendar == nil && !session.canUndo)
    #expect(model.displayedPlan == plan && position == initial)

    let nextWeek = TrainingSequenceLayout.adding(days: 7, to: dates[0])
    model.openDateCalendar(on: dates[2], position: initial, allowSelection: false) { position = $0 }
    session.calendar?.choose(nextWeek)
    session.confirmCalendar()
    #expect(position.monday == nextWeek && position.selectedDayID == initial.selectedDayID)
    #expect(session.undoText == StudentStrings.replacing(.weekDatesCount, values: ["2"]))
    model.openDateCalendar(on: nextWeek, position: position) { position = $0 }
    session.calendar?.reset()
    session.confirmCalendar()
    #expect(!session.canUndo && model.displayedPlan == plan)
    await session.flush()
    #expect(try await plans.fetchCurrentPlan(studentID: student) == plan)
  }
}

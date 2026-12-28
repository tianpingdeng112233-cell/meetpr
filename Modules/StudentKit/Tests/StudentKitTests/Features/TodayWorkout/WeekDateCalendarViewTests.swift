import CoreModels
import DesignSystem
import Foundation
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

extension TodayWorkoutWeekDateTests {
  enum AfterConfirmation: CaseIterable {
    case merged, turnedWeek, selectedAnotherDay, switchedPlan, recording, rescheduled, removed

    func refresh(_ plan: StudentPlanView, original: UUID, to date: Date) -> StudentPlanView {
      var result = plan
      if self == .rescheduled {
        result = plan.updatingDates { $0.id == original ? $0.moving(to: date, coach: date) : $0 }
      } else if self == .removed {
        result = StudentPlanView(
          cycleID: plan.cycleID, weekIndex: 1, startDate: plan.startDate,
          days: plan.days.filter { $0.id != original })
      }
      result.dateWindow = nil
      return result
    }
  }

  private func confirm(
    _ target: Date, from date: Date, editing: WeekDateEditing, session: WeekDateSession
  ) throws {
    editing.open(date)
    let calendar = try #require(session.calendar)
    calendar.choose(target)
    let view = WeekDateCalendarView(calendar: calendar, session: session, timing: .init(scale: 0))
    try view.inspect().find(button: DesignSystemStrings.confirm).tap()
  }

  @Test(arguments: AfterConfirmation.allCases)
  func conflictAfterTwoConfirmations(action: AfterConfirmation) async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = TestStudentPlanStore(seed: [student: plan])
    let plans = InMemoryStudentPlanRepository(store: store)
    let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
    let model = workout(session)
    let original = plan.days[2].id
    let moved = plan.days[1].id
    let origin = TrainingWeekPosition(selectedDayID: original, monday: dates[0])
    var position = origin
    var started = false
    let next = TrainingSequenceLayout.adding(days: 7, to: dates[0])
    let last = TrainingSequenceLayout.adding(days: 14, to: dates[0])
    let binding = Binding(get: { position }, set: { position = $0 })
    let editing = WeekDateEditing(session: session, workout: model, position: binding) { !started }

    for (date, target) in [(dates[2], next), (next, last)] {
      try confirm(target, from: date, editing: editing, session: session)
      try #require(position == TrainingWeekPosition(selectedDayID: moved, monday: target))
    }
    session.setPressing(true)  // Hold the undo countdown so a slow machine cannot submit early.
    var expected = origin
    switch action {
    case .merged: break
    case .turnedWeek:
      position.monday = next
      expected = position
    case .selectedAnotherDay:
      position.selectedDayID = original
      expected = position
    case .switchedPlan:
      let other = StudentPlanView(
        cycleID: UUID(), weekIndex: 1, startDate: dates[0], days: plan.days)
      await model.load(dayID: moved, studentID: student, preloadedPlan: other)
      try #require(model.displayedPlan?.cycleID == other.cycleID)
      expected = position
    case .recording:
      started = true
      expected.selectedDayID = moved
    case .rescheduled:
      expected.monday = next
    case .removed:
      expected = TrainingWeekPosition(selectedDayID: moved)
    }
    await store.savePublishedProjection(
      action.refresh(plan, original: original, to: next), forStudent: student)
    if action == .turnedWeek { session.turnedCalendarPage() }
    await session.flush()
    #expect(session.failure)
    #expect(position == expected)
  }

  @Test func coldRetryFailureHasNoWeekToRestore() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore())
    let next = TrainingSequenceLayout.adding(days: 7, to: dates[0])
    var position = TrainingWeekPosition(selectedDayID: plan.days[2].id, monday: dates[0])
    do {
      let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
      let model = workout(session)
      model.openDateCalendar(on: dates[2], position: position) { position = $0 }
      session.calendar?.choose(next)
      session.confirmCalendar()
    }
    let restored = WeekDateSession(studentID: student, plans: plans, directory: directory)
    let model = workout(restored)
    restored.workout = model
    try #require(model.displayedPlan?.days[1].date == next)
    await restored.flush()
    #expect(restored.failure && model.displayedPlan == plan)
    #expect(position == TrainingWeekPosition(selectedDayID: plan.days[1].id, monday: next))
  }

  @Test(arguments: [false, true])
  func reenteringTrainingPreservesOpenCalendar(explicitCoachDate: Bool) async throws {
    var current = StudentDemoSeed.makePlanView(
      today: dates[3], selectedCalendar: PlanCalendarDayIdentity.utcCalendar)
    current.dateWindow = .init(from: dates[0], to: nil)
    let store = TestStudentPlanStore(seed: [student: current])
    let plans = InMemoryStudentPlanRepository(store: store)
    let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
    let model = workout(session)
    let source = current.days[2]
    await model.load(dayID: source.id, studentID: student)
    let editing = WeekDateEditing(session: session) { date in
      model.openDateCalendar(on: date, position: .init(selectedDayID: source.id)) { _ in
        Issue.record("Refreshing must not confirm an edit")
      }
    }
    let cell = Text("23").modifier(WeekDateCellInteraction(date: source.date, editing: editing))
    let gesture = try cell.inspect().find(text: "23").simultaneousGesture(LongPressGesture.self)
    try gesture.callOnEnded(value: true)
    let calendar = try #require(session.calendar)
    calendar.choose(dates[3])
    let preview = calendar.moves
    try #require(!preview.isEmpty)

    var updated = current.updatingDates { day in
      guard explicitCoachDate, day.id == source.id else { return day }
      return StudentPlanDay(
        id: day.id, weekNumber: day.weekNumber, dayOfWeek: day.dayOfWeek,
        sortOrder: day.sortOrder, date: day.date, coachDate: day.date, exercises: day.exercises)
    }
    updated.dateWindow = .init(
      from: dates[0], to: TrainingSequenceLayout.adding(days: 28, to: dates[0]))
    await store.savePublishedProjection(updated, forStudent: student)
    await model.enterTraining()
    try #require(model.displayedPlan == updated)
    session.validateCalendar()
    #expect(session.calendar === calendar)
    #expect(session.calendar?.moves == preview)
    #expect(session.notice == nil)
  }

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

private struct UnreadWeekDateUpdates: UpdateNotesRepository {
  func seenUpdateNumber(studentID: UUID) async throws -> Int { 0 }
  func hasTraining(studentID: UUID, before today: String) async throws -> Bool { true }
  func markUpdateSeen(_ number: Int, studentID: UUID) async throws {
    Issue.record("Showing a notice must not acknowledge the update")
  }
}

extension TodayWorkoutWeekDateTests {
  private func publishedPlan(days: [StudentPlanDay]) -> StudentPlanView {
    let entry = StudentPlanHandoff.Entry(
      id: plan.cycleID, name: "W1", weeks: 1, completedTrainingDays: 1,
      totalTrainingDays: days.count, status: .current)
    return StudentPlanView(
      cycleID: plan.cycleID, handoff: .init(currentPlanID: plan.cycleID, plans: [entry]),
      weekIndex: 1, startDate: plan.startDate, days: days)
  }

  private func boundPlanNotices(for account: UUID) -> PlanNoticeSession {
    let notices = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    let request = BindRequest(
      id: UUID(), studentId: account, coachId: UUID(), status: .accepted,
      submittedAt: .distantPast, respondedAt: .distantPast, expiredAt: .distantPast)
    notices.connect(studentID: account, request: request)
    return notices
  }

  @Test(arguments: [false, true])
  func dateConflictRestoresPlanNoticePriorityBeforeUpdateNotes(coachAppended: Bool) async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let account = UUID()
    let defaults = try #require(UserDefaults(suiteName: account.uuidString))
    defer { defaults.removePersistentDomain(forName: account.uuidString) }
    let updates = UpdateNotesSession(
      studentID: account, repository: UnreadWeekDateUpdates(), defaults: defaults,
      launch: UpdateLaunch())
    await updates.prepare()
    let notices = boundPlanNotices(for: account)
    var initial = publishedPlan(days: plan.days)
    initial.dateWindow = plan.dateWindow
    let store = TestStudentPlanStore(seed: [account: initial])
    let plans = InMemoryStudentPlanRepository(store: store)
    let session = WeekDateSession(studentID: account, plans: plans, directory: directory)
    let model = TodayWorkoutViewModel(
      plans: plans, logs: InMemoryStudentTrainingLogRepository(completeHistory: true))
    model.weekDates = session
    model.planNotices = notices
    let selected = plan.days[2].id
    await model.load(dayID: selected, studentID: account)
    try #require(model.currentDay?.id == selected)
    try #require(updates.ready && notices.ready)
    try #require(await notices.presentIfNeeded(eligible: true) == false)

    // Closing the date window makes the pending save return 409 for the same plan.
    let extra = StudentPlanDay(id: UUID(), dayOfWeek: 7, date: dates[6], exercises: [])
    let refreshed = publishedPlan(days: coachAppended ? plan.days + [extra] : plan.days)
    try #require(model.moveTrainingDay(selected, to: dates[5]) != nil)
    session.setPressing(true)
    await store.savePublishedProjection(refreshed, forStudent: account)
    await session.flush()
    try #require(session.failure && session.notice == StudentStrings.localized(.weekDatesConflict))
    #expect(model.currentDay?.id == selected)
    #expect(model.displayedPlan == refreshed)

    func present() async {
      let opportunity = TodayWorkoutView.NoticeOpportunity(
        eligible: true, coached: true, updatesReady: updates.ready, revision: notices.revision,
        bound: notices.request != nil, noPlan: false, inProgress: false,
        dateBlocksUpdates: TodayWorkoutView.NoticeOpportunity.dateBlocksUpdates(
          session, plan: model.planProjection))
      await opportunity.present(plans: notices, updates: updates)
    }
    await present()
    #expect(!updates.isPresented)
    if coachAppended {
      #expect(notices.presented?.days == [extra])
      notices.accept()
    }
    try await waitUntilOnMain(timeoutMilliseconds: 6_000) { session.notice == nil }
    await present()
    #expect(updates.isPresented == !coachAppended)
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

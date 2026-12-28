import CoreModels
import Foundation
import Observation
import Testing

@testable import StudentKit

/// Follows the notice itself. A busy test host can delay its four-second timer past any fixed wait.
@MainActor
func waitForNoticeToClear(in session: WeekDateSession) async {
  while session.notice != nil {
    await withCheckedContinuation { continuation in
      withObservationTracking {
        _ = session.notice
      } onChange: {
        continuation.resume()
      }
    }
  }
}

extension TodayWorkoutWeekDateTests {
  @Test(.timeLimit(.minutes(1)), arguments: [true, false])
  func dateChangeDefersOnlyUpdateNotesThroughSaveAndVisibleFailure(conflict: Bool) async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = TestStudentPlanStore(seed: conflict ? [:] : [student: plan])
    let plans = InMemoryStudentPlanRepository(store: store)
    let datesSession = WeekDateSession(studentID: student, plans: plans, directory: directory)
    let updates = UpdateNotesSession(
      studentID: student, repository: nil, defaults: .standard, launch: UpdateLaunch(), demo: true)
    await updates.prepare()
    func opportunity() -> TodayWorkoutView.NoticeOpportunity {
      .init(
        eligible: true, coached: true, updatesReady: updates.ready, revision: nil,
        bound: true, noPlan: false, inProgress: false,
        dateBlocksUpdates: TodayWorkoutView.NoticeOpportunity.dateBlocksUpdates(
          datesSession, plan: plan))
    }

    func expectOnlyPlanAllowed(_ current: TodayWorkoutView.NoticeOpportunity) async {
      await current.present(plans: nil, updates: updates)
      #expect(!updates.isPresented)
      let notices = PlanNoticeSession(demo: .first)
      notices.connect(studentID: student, request: nil)
      await current.present(plans: notices, updates: nil)
      #expect(notices.presented != nil)
    }

    try #require(datesSession.move(plan.days[1].id, to: dates[3], in: plan))
    await expectOnlyPlanAllowed(opportunity())
    datesSession.commit()
    try #require(!datesSession.canUndo && datesSession.isSaving(planID: plan.cycleID))
    let saving = opportunity()
    await expectOnlyPlanAllowed(saving)
    await datesSession.flush()
    try #require(datesSession.failure == conflict && datesSession.notice != nil)
    if conflict {
      let warning = opportunity()
      await expectOnlyPlanAllowed(warning)
      await waitForNoticeToClear(in: datesSession)
      #expect(opportunity() != warning)
    }
    let idle = opportunity()
    #expect(idle != saving)
    await idle.present(plans: nil, updates: updates)
    #expect(updates.isPresented)
  }

  @Test func previewingNextPlanStillDefersUpdateNotesWhileCurrentDatesSave() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let fixture = HandoffWorkoutFixture()
    let current = StudentPlanView(
      cycleID: fixture.current.cycleID, dateWindow: plan.dateWindow,
      handoff: fixture.current.handoff, weekIndex: 1, startDate: dates[0], days: plan.days)
    let store = TestStudentPlanStore(seed: [student: current])
    let session = WeekDateSession(
      studentID: student, plans: InMemoryStudentPlanRepository(store: store), directory: directory)
    func blockedOnPreview() -> Bool {
      TodayWorkoutView.NoticeOpportunity.dateBlocksUpdates(session, plan: fixture.upcoming)
    }

    try #require(session.move(current.days[1].id, to: dates[3], in: current))
    session.commit()
    try #require(session.isSaving(planID: current.cycleID))
    #expect(blockedOnPreview())
    await session.flush()
    #expect(!blockedOnPreview())
  }
}

extension TodayWorkoutWeekDateTests {
  @Test func calendarPreviewsWithoutSavingAndMergesFromVisibleDates() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let session = WeekDateSession(studentID: UUID(), plans: plans, directory: directory)
    let model = workout(session)
    let initial = TrainingWeekPosition(selectedDayID: plan.days[2].id, monday: dates[0])
    var position = initial
    let first = plan.days[1].id
    model.openDateCalendar(on: dates[2], position: initial) { position = $0 }
    let calendar = try #require(session.calendar)
    #expect(!calendar.shiftRest)
    calendar.choose(dates[5])
    #expect(calendar.moves == [first: dates[5], plan.days[2].id: dates[6]])
    #expect(model.displayedPlan == plan)
    #expect(position == initial)
    #expect(!session.canUndo)
    calendar.choose(dates[2])
    #expect(calendar.moves.isEmpty)
    calendar.choose(dates[3])
    session.confirmCalendar()
    #expect(session.calendar == nil)
    #expect(position.selectedDayID == first)
    #expect(session.canUndo)
    model.openDateCalendar(on: dates[0], position: position) { position = $0 }
    let second = try #require(session.calendar)
    #expect(second.source.day.date == dates[3])
    session.enteredBackground()
    #expect(session.calendar === second && session.canUndo)
    second.choose(dates[6])
    session.cancelCalendar()
    #expect(session.canUndo && session.calendar == nil)
    #expect(model.displayedPlan?.days[1].date == dates[3])
    model.openDateCalendar(on: dates[1], position: position) { position = $0 }
    let third = try #require(session.calendar)
    third.choose(dates[5])
    session.confirmCalendar()
    #expect(model.displayedPlan?.days[1].date == dates[5])
    #expect(session.undo() == initial)
    #expect(model.displayedPlan == plan)
  }
}

extension TodayWorkoutWeekDateTests {
  @Test func resetIsAPreviewAndBecomesTheBaselineForFurtherChoices() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
    let model = workout(session)
    let first = plan.days[1].id
    let second = plan.days[2].id
    var position = TrainingWeekPosition(selectedDayID: first, monday: dates[0])
    model.openDateCalendar(on: dates[2], position: position) { position = $0 }
    let original = try #require(session.calendar)
    #expect(!original.canReset)
    let chinese = Locale(identifier: "zh-Hans")
    #expect(original.title(locale: chinese) == "W1D2 周三 12/23")
    original.choose(dates[5])
    #expect(original.title(locale: chinese) == "W1D2 12/23 → 周六 12/26")
    #expect(original.canReset)
    original.reset()
    #expect(!original.canReset && original.moves.isEmpty)
    original.choose(dates[5])
    session.confirmCalendar()
    await session.flush()
    let moved = try #require(model.displayedPlan)
    #expect(moved.days[2].date == dates[6])
    model.openDateCalendar(on: dates[5], position: position) { position = $0 }
    let reopened = try #require(session.calendar)
    #expect(reopened.canReset && reopened.moves.isEmpty)
    reopened.reset()
    #expect(reopened.moves == [first: dates[2], second: dates[4]])
    #expect(!reopened.canReset)
    reopened.choose(dates[5])
    #expect(reopened.moves.isEmpty && reopened.canReset)
    reopened.choose(dates[3])
    #expect(reopened.moves == [first: dates[3], second: dates[4]])
    session.cancelCalendar()
    #expect(model.displayedPlan == moved)
    session.coach = ActiveCoachContext(coachID: UUID(), coachDisplayName: "Chen")
    var sent = [String]()
    session.send = { text, _ in sent.append(text) }
    model.openDateCalendar(on: dates[5], position: position) { position = $0 }
    session.calendar?.choose(dates[3])
    session.confirmCalendar()
    #expect(session.canUndo && sent.isEmpty)
    model.openDateCalendar(on: dates[3], position: position) { position = $0 }
    session.calendar?.reset()
    session.confirmCalendar()
    #expect(session.undoText == StudentStrings.localized(.dateCalendarRestored))
    #expect(model.displayedPlan?.days.map(\.date) == plan.days.map(\.date))
    await session.flush()
    #expect(sent == [StudentStrings.localized(.dateCalendarRestoreMessage)])
  }
}

extension TodayWorkoutWeekDateTests {
  @Test func toggleRejectsOverflowAndRemembersOnlyThisStudent() throws {
    let account = UUID()
    defer {
      UserDefaults.standard.removeObject(forKey: "meetpr.student_date_calendar.shift.\(account)")
    }
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore())
    let session = WeekDateSession(studentID: account, plans: plans, directory: directory)
    let model = workout(session)
    var limited = plan
    limited.dateWindow = .init(from: dates[0], to: dates[5])
    model.applyPlanProjection(limited)
    let position = TrainingWeekPosition(selectedDayID: plan.days[1].id, monday: dates[0])
    model.openDateCalendar(on: dates[1], position: position) { _ in }
    let calendar = try #require(session.calendar)
    calendar.choose(dates[4])
    #expect(calendar.moves.count == 2)
    calendar.setShiftRest(true)
    #expect(calendar.moves.isEmpty && calendar.warning != nil)
    calendar.choose(dates[3])
    #expect(calendar.moves[plan.days[2].id] == dates[5])
    calendar.choose(dates[1])
    #expect(calendar.moves == [plan.days[1].id: dates[1]])
    session.cancelCalendar()
    let same = WeekDateSession(studentID: account, plans: plans, directory: directory)
    let other = WeekDateSession(studentID: UUID(), plans: plans, directory: directory)
    let next = workout(same)
    let separate = workout(other)
    next.openDateCalendar(on: dates[0], position: position) { _ in }
    separate.openDateCalendar(on: dates[0], position: position) { _ in }
    #expect(same.calendar?.shiftRest == true)
    #expect(other.calendar?.shiftRest == false)
  }
}

extension TodayWorkoutWeekDateTests {
  @Test func refreshInvalidatesPreview() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore())
    let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
    let model = workout(session)
    func open() {
      model.openDateCalendar(on: dates[2], position: .init()) { _ in
        Issue.record("Unexpected selection")
      }
    }
    var readOnly = plan
    readOnly.dateWindow = nil
    model.applyPlanProjection(readOnly)
    open()
    #expect(session.calendar == nil)
    model.applyPlanProjection(plan)
    open()
    session.calendar?.choose(dates[3])
    let completed = plan.updatingDates {
      $0.id == plan.days[1].id
        ? $0.replacingCompletion(completedAt: dates[3], source: "manual") : $0
    }
    model.applyPlanProjection(completed)
    session.validateCalendar()
    #expect(session.calendar == nil && !session.canUndo)
    model.applyPlanProjection(plan)
    open()
    let changed = plan.updatingDates {
      $0.id == plan.days[2].id ? $0.moving(to: dates[6], coach: dates[6]) : $0
    }
    model.applyPlanProjection(changed)
    session.confirmCalendar()
    #expect(session.calendar == nil && !session.canUndo)
    #expect(session.notice == StudentStrings.localized(.weekDatesConflict))
    open()
    let replacement = StudentPlanView(
      cycleID: UUID(), weekIndex: 1, startDate: dates[0], days: plan.days)
    await model.load(dayID: nil, studentID: student, preloadedPlan: replacement)
    #expect(model.displayedPlan?.cycleID == replacement.cycleID)
    session.validateCalendar()
    #expect(session.calendar == nil)
  }

  @Test func cannotOpenWhileDateWriteIsInFlight() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
    let model = workout(session)
    try #require(model.moveTrainingDay(plan.days[1].id, to: dates[3]) != nil)
    session.turnedCalendarPage()
    #expect(session.isSaving(planID: plan.cycleID))
    model.openDateCalendar(on: dates[3], position: .init()) { _ in Issue.record("Unexpected move") }
    #expect(session.calendar == nil)
    await session.flush()
  }
}

extension TrainingWeekCalendarTests {
  @Test func resetSkipsCompletedDatesAndKeepsTrainingOrder() throws {
    let dates = try ["2026-12-21", "2026-12-22", "2026-12-23", "2026-12-24", "2026-12-25"].map {
      try Date($0 + "T00:00:00Z", strategy: .iso8601)
    }
    let done = StudentPlanDay(id: UUID(), date: dates[0], completedAt: dates[0], exercises: [])
    let one = StudentPlanDay(
      id: UUID(), dayOfWeek: 2, date: dates[3], coachDate: dates[0], exercises: [])
    let two = StudentPlanDay(
      id: UUID(), dayOfWeek: 3, date: dates[4], coachDate: dates[1], exercises: [])
    let page = TrainingSequenceLayout.page(days: [two, one, done], selectedDayID: two.id)
    #expect(page.resetDates == [one.id: dates[1], two.id: dates[2]])
    #expect(page.calendarSource(on: dates[0])?.id == two.id)
    #expect(page.calendarSource(on: dates[3])?.id == one.id)
    let other = TrainingSequenceLayout.page(days: [one, two, done], selectedDayID: done.id)
    #expect(other.calendarSource(on: dates[2])?.id == one.id)
  }
}

extension TodayWorkoutWeekDateTests {
  @Test func calendarRechecksAvailabilityWhenOtherWorkoutsFinishOrWindowShrinks() throws {
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore())
    let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
    let model = workout(session)
    model.openDateCalendar(on: dates[2], position: .init()) { _ in }
    session.calendar?.choose(dates[3])
    var updated = plan.updatingDates {
      $0.id == plan.days[2].id
        ? $0.replacingCompletion(completedAt: dates[4], source: "manual") : $0
    }
    model.applyPlanProjection(updated)
    session.validateCalendar()
    let calendar = try #require(session.calendar)
    #expect(calendar.moves == [plan.days[1].id: dates[3]])
    #expect(calendar.placement(on: dates[4]) == .unavailable)
    updated.dateWindow = .init(from: dates[0], to: dates[2])
    model.applyPlanProjection(updated)
    session.validateCalendar()
    #expect(session.calendar?.moves.isEmpty == true)
    #expect(session.calendar?.warning != nil)
    #expect(!session.canUndo)
  }

  @Test func twoCalendarConfirmationsSummarizeTheNetShiftAndSendOnce() async throws {
    let account = UUID()
    defer {
      try? FileManager.default.removeItem(at: directory)
      UserDefaults.standard.removeObject(forKey: "meetpr.student_date_calendar.shift.\(account)")
    }
    let unfinished = plan.updatingDates {
      $0.replacingCompletion(completedAt: nil, source: nil)
    }
    let store = TestStudentPlanStore(seed: [account: unfinished])
    let session = WeekDateSession(
      studentID: account, plans: InMemoryStudentPlanRepository(store: store), directory: directory)
    session.coach = ActiveCoachContext(coachID: UUID(), coachDisplayName: "Chen")
    var sent = [String]()
    session.send = { text, _ in sent.append(text) }
    let model = workout(session)
    model.applyPlanProjection(unfinished)
    var position = TrainingWeekPosition(selectedDayID: plan.days[0].id, monday: dates[0])
    model.openDateCalendar(on: dates[0], position: position) { position = $0 }
    let calendar = try #require(session.calendar)
    calendar.setShiftRest(true)
    calendar.choose(dates[4])
    session.confirmCalendar()
    #expect(session.undoText == StudentStrings.replacing(.dateCalendarShifted, values: ["4"]))
    model.openDateCalendar(on: dates[4], position: position) { position = $0 }
    session.calendar?.choose(dates[5])
    session.confirmCalendar()
    #expect(session.undoText == StudentStrings.replacing(.dateCalendarShifted, values: ["5"]))
    #expect(sent.isEmpty)
    await session.flush()
    #expect(sent.count == 1)
    #expect(sent.first?.contains("W1D1") == true)
    let summary = StudentStrings.replacing(
      .dateCalendarShiftMessage, values: ["5"], locale: .current, explicitLanguage: true)
    #expect(sent.first?.hasSuffix(summary) == true)
  }
}

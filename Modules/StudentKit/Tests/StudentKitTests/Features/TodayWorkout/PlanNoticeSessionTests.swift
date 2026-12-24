import CoreModels
import Foundation
import RepositoryContracts
import Testing

@testable import StudentKit

@MainActor
struct PlanNoticeSessionTests {
  let student = UUID()
  let coach = UUID()
  let calendar = PlanCalendarDayIdentity.utcCalendar

  func binding(id: UUID = UUID(), ended: Date? = nil, status: BindRequestStatus = .accepted)
    -> BindRequest
  {
    BindRequest(
      id: id, studentId: student, coachId: coach, coachDisplayName: "陈教练",
      status: status, submittedAt: .distantPast, respondedAt: .distantPast,
      endedAt: ended, expiredAt: .distantPast)
  }

  @Test func dismissalWaitsForRealReturnAcrossFourOrFreshLaunch() async throws {
    let store = PlanNoticeStore(defaults: nil)
    let request = binding()
    let session = PlanNoticeSession(store: store)
    let day = StudentPlanDay(id: UUID(), date: .distantPast, exercises: [])
    let plan = PlanNotice.Plan(id: UUID(), name: "A", status: .current, days: [day])
    session.connect(studentID: student, request: request)
    session.receive([plan], hasHistory: false)
    #expect(await session.presentIfNeeded(eligible: false) == false)
    #expect(session.presented == nil)
    #expect(await session.presentIfNeeded(eligible: true))
    let before = Date(timeIntervalSince1970: 14399)
    session.dismiss(now: before, calendar: calendar)
    #expect(await session.presentIfNeeded(eligible: true))
    #expect(session.presented == nil)
    session.returnFromBackground(now: before, calendar: calendar)
    session.receive([plan], hasHistory: false)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented == nil)
    session.returnFromBackground(now: before.addingTimeInterval(1), calendar: calendar)
    session.receive([plan], hasHistory: false)
    #expect(await session.presentIfNeeded(eligible: true))
    #expect(session.presented?.planID == plan.id)
    session.dismiss(now: before, calendar: calendar)
    let cold = PlanNoticeSession(store: store)
    cold.connect(studentID: student, request: request)
    cold.receive([plan], hasHistory: false)
    #expect(await cold.presentIfNeeded(eligible: true))
    cold.accept()
    #expect(cold.presented == nil)
    #expect(await cold.presentIfNeeded(eligible: true))
    _ = await cold.presentIfNeeded(eligible: false)
    #expect(await cold.presentIfNeeded(eligible: true) == false)
  }
}

extension PlanNoticeSessionTests {
  @Test(arguments: ["checked", "failed", "finished"])
  func trainingAcceptsAllWithoutSwitchingTheSelectedDay(_ action: String) async throws {
    let fixture = HandoffWorkoutFixture()
    let store = PlanNoticeStore(defaults: nil)
    let request = binding()
    let session = PlanNoticeSession(store: store)
    session.connect(studentID: student, request: request)
    let model = TodayWorkoutViewModel(
      plans: fixture.repository, logs: InMemoryStudentTrainingLogRepository())
    session.receive([], hasHistory: false)
    model.planNotices = session
    await model.load(dayID: nil, studentID: student)
    let selected = try #require(model.currentDay)
    let current = fixture.current.cycleID
    session.receive(
      [
        .init(id: current, name: "Old", status: .current, days: [selected]),
        .init(
          id: fixture.upcoming.cycleID, name: "Next", status: .upcoming,
          days: fixture.upcoming.days),
      ], hasHistory: false)
    #expect(await session.presentIfNeeded(eligible: true))
    session.dismiss()
    if action == "finished" {
      #expect(await model.completeCurrentDay())
    } else {
      #expect(await model.commitSet(rowIndex: 0, failed: action == "failed"))
    }
    #expect(model.currentDay?.id == selected.id)
    let cold = PlanNoticeSession(store: store)
    cold.connect(studentID: student, request: request)
    cold.receive(
      [.init(id: current, name: "Old", status: .current, days: [selected])],
      hasHistory: false)
    #expect(await cold.presentIfNeeded(eligible: true) == false)
  }
}

extension PlanNoticeSessionTests {
  @Test func upcomingDetailsLoadOnceBeforePresentationWithoutChangingTheDay() async throws {
    let fixture = HandoffWorkoutFixture()
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    session.connect(studentID: student, request: binding())
    let repository = NoticeRepository(fixture: fixture)
    let model = TodayWorkoutViewModel(
      plans: repository, logs: InMemoryStudentTrainingLogRepository(completeHistory: true))
    model.planNotices = session
    await model.load(dayID: nil, studentID: student)
    #expect(await session.presentIfNeeded(eligible: true) == false)
    #expect(await repository.details == 0)
    let selected = model.currentDay?.id
    await repository.publishNext()
    await model.refreshCurrentPlan(dayID: selected, studentID: student)
    #expect(await repository.details == 1)
    #expect(await session.presentIfNeeded(eligible: true))
    #expect(session.presented?.isUpcoming == true)
    session.accept()
    #expect(model.currentDay?.id == selected)
    #expect(model.planProjection?.cycleID == fixture.current.cycleID)
    _ = await session.presentIfNeeded(eligible: false)
    await model.refreshCurrentPlan(dayID: selected, studentID: student)
    #expect(await session.presentIfNeeded(eligible: true) == false)
    #expect(await repository.details == 1)
  }
}

actor NoticeRepository: StudentPlanRepository {
  let fixture: HandoffWorkoutFixture
  var visible: [Int]?
  var unavailable = false
  func publish(_ days: [Int], unavailable: Bool = false) {
    visible = days
    published = true
    self.unavailable = unavailable
  }
  var extended = false
  func extend() { extended = true }
  private var next: StudentPlanView {
    let plan = fixture.upcoming
    if let visible {
      return StudentPlanView(
        cycleID: plan.cycleID, weekIndex: 1, startDate: plan.startDate,
        days: visible.map {
          StudentPlanDay(id: UUID(), dayOfWeek: $0, date: .distantFuture, exercises: [])
        })
    }
    guard extended else { return plan }
    let extra = StudentPlanDay(id: UUID(), weekNumber: 3, date: .distantFuture, exercises: [])
    return StudentPlanView(
      cycleID: plan.cycleID, weekIndex: plan.weekIndex, startDate: plan.startDate,
      days: plan.days + [extra])
  }
  var published = false
  var details = 0
  var cleared = false
  func clearCompletions() { cleared = true }
  init(fixture: HandoffWorkoutFixture) {
    self.fixture = fixture
  }
  func publishNext() { published = true }
  func fetchCurrentPlan(studentID: UUID) async throws -> StudentPlanView? {
    var plan = fixture.current
    if cleared {
      plan = StudentPlanView(
        cycleID: plan.cycleID, weekIndex: plan.weekIndex, startDate: plan.startDate,
        days: plan.days.map { $0.replacingCompletion(completedAt: nil, source: nil) })
    }
    let plans = published ? [plan, next] : [plan]
    plan.handoff = StudentPlanHandoff(
      currentPlanID: plan.cycleID,
      plans: plans.map { item in
        .init(
          id: item.cycleID, name: "Plan", weeks: extended && item.cycleID != plan.cycleID ? 3 : 2,
          completedTrainingDays: item.days.count { $0.completedAt != nil },
          totalTrainingDays: item.days.count,
          status: item.cycleID == plan.cycleID ? .current : .upcoming)
      })
    return plan
  }
  func fetchCycleDays(studentID: UUID) async throws -> [StudentPlanDay] { fixture.current.days }
  func fetchPlan(id: UUID, studentID: UUID) async throws -> StudentPlanView? {
    details += 1
    if unavailable { throw URLError(.notConnectedToInternet) }
    return next
  }
}

extension PlanNoticeSessionTests {
  @Test func demoContentMatchesThePrototypeAndUsesOnlyMemory() async throws {
    let locale = Locale(identifier: "zh-Hans")
    struct Example {
      let scene: PlanNoticeDemo
      let summary: String
      let toast: String
      let weeks: [Int]
    }
    let expectations: [Example] = [
      .init(scene: .first, summary: "冬季力量期 · W1–W6 · 24 节", toast: "已接收新计划", weeks: [1]),
      .init(
        scene: .extended, summary: "冬季力量期 · 新增 W5–W6 · 8 节", toast: "已接收，新增 W5–W6", weeks: [5, 6]),
      .init(scene: .half, summary: "冬季力量期 · W5 新增 2 节", toast: "已接收，W5 新增 2 节", weeks: [5]),
      .init(scene: .next, summary: "赛前强度期 · W1–W8 · 32 节", toast: "已接收新计划", weeks: [1]),
    ]
    for item in expectations {
      let scenario = item.scene
      let session = PlanNoticeSession(demo: scenario)
      session.connect(studentID: student, request: nil)
      #expect(await session.presentIfNeeded(eligible: true))
      let notice = try #require(session.presented)
      let copy = PlanNoticeText(notice, coach: session.request?.coachDisplayName, locale: locale)
      #expect(copy.accept == "接收计划")
      #expect(copy.summary == item.summary)
      #expect(copy.toast == item.toast)
      #expect(copy.rows.map(\.week) == item.weeks)
      #expect((copy.hint != nil) == (scenario == .next))
      if scenario == .extended {
        #expect(copy.rows[0].dates.map { calendar.component(.day, from: $0) } == [30, 1, 2, 4])
      }
      session.accept()
      #expect(session.toast == notice)
    }
  }
}

extension PlanNoticeSessionTests {
  @Test func dismissBrowseAndTrainAcceptsTheNextPlanAcrossLaunches() async throws {
    let fixture = HandoffWorkoutFixture()
    let store = PlanNoticeStore(defaults: nil)
    let session = PlanNoticeSession(store: store)
    let request = binding()
    session.connect(studentID: student, request: request)
    let repository = NoticeRepository(fixture: fixture)
    let model = TodayWorkoutViewModel(
      plans: repository, logs: InMemoryStudentTrainingLogRepository(completeHistory: true))
    model.planNotices = session
    await model.load(dayID: nil, studentID: student)
    await repository.publishNext()
    await model.refreshCurrentPlan(dayID: model.currentDay?.id, studentID: student)
    #expect(await session.presentIfNeeded(eligible: true))
    session.dismiss()
    await model.browseAdjacentPlan(forward: true)
    #expect(model.isPreviewingPlan)
    #expect(await model.commitSet(rowIndex: 0, failed: true))
    let cold = PlanNoticeSession(store: store)
    cold.connect(studentID: student, request: request)
    cold.receive(
      [
        .init(
          id: fixture.upcoming.cycleID, name: "Next", status: .current,
          days: fixture.upcoming.days)
      ], hasHistory: true)
    #expect(await cold.presentIfNeeded(eligible: true) == false)
  }

  @Test func preloadedWorkoutDoesNotGiveTheDateIntroPriority() async {
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    session.connect(studentID: student, request: binding())
    #expect(await session.presentIfNeeded(eligible: true))
    #expect(session.presented == nil)
  }

  @Test func newContentAfterClosingAnEarlierCardCanAppearImmediately() async {
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    session.connect(studentID: student, request: binding())
    let first = StudentPlanDay(id: UUID(), date: .distantPast, exercises: [])
    let initial = PlanNotice.Plan(id: UUID(), name: "One", status: .current, days: [first])
    session.receive([initial], hasHistory: false)
    _ = await session.presentIfNeeded(eligible: true)
    session.accept()
    let extra = StudentPlanDay(id: UUID(), weekNumber: 2, date: .distantPast, exercises: [])
    session.receive(
      [
        .init(id: initial.id, name: "One", status: .current, days: [first, extra])
      ], hasHistory: false)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented?.kind == .extended)
  }
}

extension PlanNoticeSessionTests {
  @Test func bindingAndStudentScopeSurviveReopeningTheStore() async throws {
    let name = "PlanNoticeTests-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let request = binding()
    let day = StudentPlanDay(id: UUID(), date: .distantPast, exercises: [])
    let plan = PlanNotice.Plan(id: UUID(), name: "A", status: .current, days: [day])
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: defaults))
    for inactive in [nil, binding(ended: .distantPast), binding(status: .pending)] {
      session.connect(studentID: student, request: inactive)
      session.receive([plan], hasHistory: false)
      #expect(await session.presentIfNeeded(eligible: true) == false)
    }
    session.connect(studentID: student, request: request)
    session.receive([plan], hasHistory: false)
    _ = await session.presentIfNeeded(eligible: true)
    session.accept()
    session.connect(studentID: UUID(), request: request)
    #expect(session.toast == nil)
    let cold = PlanNoticeSession(store: PlanNoticeStore(defaults: defaults))
    cold.connect(studentID: student, request: request)
    cold.receive([plan], hasHistory: false)
    #expect(await cold.presentIfNeeded(eligible: true) == false)
    cold.connect(studentID: student, request: binding())
    cold.receive([plan], hasHistory: false)
    cold.acceptAll(studentID: student, binding: request.id, at: .distantPast)
    #expect(await cold.presentIfNeeded(eligible: true))
    #expect(cold.presented?.planID == plan.id)
  }

  @Test func upgradeWithOneFailedSetButNoCompletedDayIsSilent() async throws {
    let fixture = HandoffWorkoutFixture()
    let repository = NoticeRepository(fixture: fixture)
    let day = try #require(fixture.current.days.last)
    let exercise = try #require(day.exercises.first)
    let log = StudentSetLog(
      id: UUID(), studentID: student, planExerciseID: exercise.id,
      setIndex: 0, loggedAt: .now, weightKg: 60, reps: 1, completed: true, failed: true)
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    session.connect(studentID: student, request: binding())
    let model = TodayWorkoutViewModel(
      plans: repository,
      logs: InMemoryStudentTrainingLogRepository(seed: [log], completeHistory: true))
    model.planNotices = session
    await repository.clearCompletions()
    await model.load(dayID: day.id, studentID: student)
    #expect(model.currentDay?.id == day.id)
    #expect(await session.presentIfNeeded(eligible: true) == false)
    await repository.publishNext()
    await model.refreshCurrentPlan(dayID: day.id, studentID: student)
    #expect(await session.presentIfNeeded(eligible: true))
    #expect(session.presented?.planID == fixture.upcoming.cycleID)
  }

  @Test func stalePlanOrHistoryCannotInitializeTheReceipt() async throws {
    let fixture = HandoffWorkoutFixture()
    let repository = NoticeRepository(fixture: fixture)
    await repository.clearCompletions()
    let current = try #require(try await repository.fetchCurrentPlan(studentID: student))
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    let request = binding()
    session.connect(studentID: student, request: request)
    await session.receive(
      WorkoutPlanLoad(plan: current, isFresh: false),
      records: .init(planned: [], added: [], isCompleteLedger: true), repository: repository)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented == nil)
    await session.receive(
      WorkoutPlanLoad(plan: current),
      records: .init(planned: [], added: [], isAuthoritative: false, isCompleteLedger: true),
      repository: repository)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented == nil)
    await session.receive(
      WorkoutPlanLoad(plan: current),
      records: .init(planned: [], added: [], isCompleteLedger: true), repository: repository
    )
    let filled = StudentSetLog(
      id: UUID(), studentID: student, planExerciseID: UUID(), setIndex: 0, loggedAt: .now,
      weightKg: nil, reps: 1, completed: true, filledBy: "silent")
    session.recorded(filled, binding: request.id)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented?.kind == .new)
  }
}

extension PlanNoticeSessionTests {
  @Test(arguments: [true, false])
  func dismissedUpcomingIsNotFetchedOnEveryRefresh(byButton: Bool) async throws {
    let fixture = HandoffWorkoutFixture()
    let repository = NoticeRepository(fixture: fixture)
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    session.connect(studentID: student, request: binding())
    let model = TodayWorkoutViewModel(
      plans: repository, logs: InMemoryStudentTrainingLogRepository(completeHistory: true))
    model.planNotices = session
    await model.load(dayID: nil, studentID: student)
    await repository.publishNext()
    await model.refreshCurrentPlan(dayID: model.currentDay?.id, studentID: student)
    #expect(await session.presentIfNeeded(eligible: true))
    session.dismiss()
    _ = await session.presentIfNeeded(eligible: false)
    await model.refreshCurrentPlan(dayID: model.currentDay?.id, studentID: student)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented == nil)
    #expect(await repository.details == 1)
    await repository.extend()
    await model.refreshCurrentPlan(dayID: model.currentDay?.id, studentID: student)
    if byButton {
      #expect(await session.presentIfNeeded(eligible: true))
      session.accept()
    } else {
      _ = await session.presentIfNeeded(eligible: false)
      #expect(await model.commitSet(rowIndex: 0, failed: true))
    }
    _ = await session.presentIfNeeded(eligible: false)
    await model.refreshCurrentPlan(dayID: model.currentDay?.id, studentID: student)
    #expect(await session.presentIfNeeded(eligible: true) == false)
    #expect(await repository.details == 2)
  }
}

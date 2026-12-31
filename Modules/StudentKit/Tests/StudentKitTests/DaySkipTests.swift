import CoreModels
import Foundation
import Networking
import Testing

@testable import StudentKit

@MainActor
struct DaySkipTests {
  let student = UUID()
  let calendar = PlanCalendarDayIdentity.utcCalendar

  func plan() throws -> StudentPlanView {
    let seed = StudentAddedTestPlan.unsettledDemo()
    let dates = [23, 25, 28, 30, 31]
    let days = try dates.enumerated().map { index, date in
      let instant = try Date("2026-12-\(date)T00:00:00Z", strategy: .iso8601)
      return StudentPlanDay(
        id: UUID(), weekNumber: index < 2 ? 3 : 4,
        dayOfWeek: calendar.component(.weekday, from: instant) - 1, date: instant,
        completedAt: [25, 28].contains(date) ? instant : nil,
        exercises: seed.days[index % seed.days.count].exercises)
    }
    return StudentPlanView(
      cycleID: seed.cycleID, daySkipEnabled: true, weekIndex: 3, startDate: days[0].date, days: days
    )
  }

  @Test func eligibility() async throws {
    var plan = try plan()
    let student = self.student
    let boundary = try Date("2026-12-30T04:00:00Z", strategy: .iso8601)
    let repo = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let model = TodayWorkoutViewModel(
      plans: repo, logs: InMemoryStudentTrainingLogRepository(),
      calendar: calendar, now: { boundary })
    await model.load(dayID: nil, studentID: student)
    #expect(model.currentDay?.id == plan.days[0].id)
    #expect(model.daySkipAction(bound: true) == .request)
    #expect(model.daySkipAction(bound: false) == nil)
    #expect(model.daySkipAction(bound: true, at: .distantPast) == .request)
    await model.load(dayID: plan.days[1].id, studentID: student)
    #expect(model.daySkipAction(bound: true) == nil)
    await model.load(dayID: plan.days[4].id, studentID: student)
    #expect(model.daySkipAction(bound: true) == nil)
    await model.load(dayID: plan.days[3].id, studentID: student)
    #expect(model.daySkipAction(bound: true, at: boundary.addingTimeInterval(-1)) == nil)
    #expect(model.daySkipAction(bound: true, at: boundary) == .request)
    plan.daySkipEnabled = false
    model.applyPlanProjection(plan)
    #expect(model.daySkipAction(bound: true) == nil)
    plan.handoff = StudentPlanHandoff(
      currentPlanID: nil,
      plans: [
        .init(
          id: plan.cycleID, name: "", weeks: 4, completedTrainingDays: 2,
          totalTrainingDays: 5, status: .past)
      ])
    plan.daySkipEnabled = true
    model.applyPlanProjection(plan)
    #expect(model.daySkipAction(bound: true) == nil)
  }
}

extension DaySkipTests {
  @Test func transitionsAndReopening() async throws {
    let original = try plan()
    let store = TestStudentPlanStore(seed: [student: original])
    let repo = InMemoryStudentPlanRepository(store: store, demoDaySkip: true)
    let model = TodayWorkoutViewModel(plans: repo, logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: nil, studentID: student)
    let first = original.days[0].id
    func request() async {
      model.beginDaySkip()
      model.skipSession.reason = "rest"
      await model.submitDaySkip(coach: "Coach")
      #expect(model.daySkipAction(bound: true) == .withdraw)
    }
    await request()
    await model.removeDaySkip()
    #expect(model.daySkipAction(bound: true) == .request)
    await request()
    await model.demoDecision(.declined)
    #expect(model.skipStatus(for: original.days[0].id) == .declined)
    #expect(model.daySkipAction(bound: true) == .request)
    await request()
    await model.demoDecision(.approved)
    #expect(model.currentDay?.id == original.days[3].id)
    let reopened = TodayWorkoutViewModel(plans: repo, logs: InMemoryStudentTrainingLogRepository())
    await reopened.load(dayID: nil, studentID: student)
    #expect(reopened.currentDay?.id == original.days[3].id)
    await reopened.load(dayID: first, studentID: student)
    var disabled = try #require(reopened.planProjection)
    disabled.daySkipEnabled = false
    reopened.applyPlanProjection(disabled)
    #expect(reopened.daySkipAction(bound: true) == .restore)
    #expect(!reopened.canWrite(disabled.days[0]))
    #expect(await reopened.completeCurrentDay() == false)
    await reopened.removeDaySkip()
    #expect(reopened.skipStatus(for: first) == nil)
    #expect(reopened.canWrite(original.days[0]))
  }

  @Test func localRecordOnlyClearsItsOwnDay() async throws {
    var initial = try plan()
    initial = initial.updatingDates { day in
      var day = day
      day.skip = DaySkip(id: UUID(), status: .pending, reason: "rest", requestedAt: .now)
      return day
    }
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) { _ in
      throw URLError(.notConnectedToInternet)
    }
    let repo = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: initial]))
    let model = TodayWorkoutViewModel(
      plans: repo, logs: InMemoryStudentTrainingLogRepository(), setSyncQueue: queue)
    await model.load(dayID: nil, studentID: student)
    #expect(model.daySkipAction(bound: true) == .withdraw)
    #expect(await model.commitSet(rowIndex: 0))
    #expect(queue.pendingCount == 1)
    #expect(model.skipStatus(for: initial.days[0].id) == nil)
    #expect(model.daySkipAction(bound: true) == nil)
    #expect(model.skipStatus(for: initial.days[3].id) == .pending)
  }
}

extension DaySkipTests {
  @Test func validationAndRetry() async throws {
    let session = DaySkipSession()
    let day = try plan().days[0]
    session.open(day)
    session.reason = " \n "
    #expect(!session.canSend)
    let reason = String(repeating: "🦊", count: 200)
    session.reason = reason + "!"
    #expect(session.reason == reason)
    #expect(session.canSend)
    let client = try #require(session.draft?.id)
    let recorder = SkipRecorder()
    let failed = await session.send(using: recorder, student: student)
    #expect(failed == .failure)
    #expect(session.failure == StudentStrings.localized(.studentNotificationComponents006))
    // The field writes its text back once it is enabled again. The message has to survive that.
    session.reason = reason
    #expect(session.failure != nil)
    #expect(session.reason == reason)
    #expect(session.draft?.id == client)
    let retry = await session.send(using: recorder, student: student)
    #expect(await recorder.ids == [client, client])
    #expect(retry == .saved(nil))
    #expect(session.draft == nil)
    session.open(day)
    #expect(session.draft?.id != client)
    session.cancel()
    #expect(session.reason.isEmpty)
  }

  @Test(arguments: [
    "DAY_SKIP_DISABLED", "PLAN_NOT_ACTIVE", "PLAN_DAY_REST", "DAY_COMPLETED",
    "DAY_HAS_RECORDS", "DAY_NOT_SKIPPABLE", "DAY_ALREADY_SKIPPED", "CONTENT_BLOCKED",
    "NOT_PLAN_STUDENT", "CHAT_BIND_REQUIRED",
  ])
  func serviceErrors(code: String) async throws {
    let session = DaySkipSession()
    session.open(try plan().days[0])
    session.reason = "rest"
    let status =
      code == "CONTENT_BLOCKED"
      ? 422
      : (["CHAT_BIND_REQUIRED", "NOT_PLAN_STUDENT"].contains(code) ? 403 : 409)
    let recorder = SkipRecorder(
      error: APIError.httpStatus(status, Data(#"{"error":"\#(code)"}"#.utf8)))
    let outcome = await session.send(using: recorder, student: student)
    if status == 409 {
      #expect(outcome == .refresh)
      #expect(session.draft == nil)
      #expect(session.toast == StudentStrings.localized(.skipChanged))
    } else {
      #expect(outcome == .failure)
      #expect(session.reason == "rest")
      #expect(session.draft != nil)
      if status == 422 { #expect(session.failure == StudentStrings.localized(.contentBlocked)) }
    }
  }
}

private actor SkipRecorder: DaySkipRepository {
  var ids: [UUID] = []
  let error: any Error
  init(error: any Error = URLError(.notConnectedToInternet)) { self.error = error }

  func requestSkip(dayID: UUID, studentID: UUID, clientID: UUID, reason: String)
    async throws -> DaySkip?
  {
    ids.append(clientID)
    if ids.count == 1 { throw error }
    return nil
  }

  func removeSkip(dayID: UUID, studentID: UUID) async throws {}
}

extension DaySkipTests {
  @Test func demoOpensOnMissedDay() async throws {
    let demo = StudentDemoSeed.daySkipPlan()
    let repo = InMemoryStudentPlanRepository(
      store: TestStudentPlanStore(seed: [student: demo]), demoDaySkip: true)
    let model = TodayWorkoutViewModel(plans: repo, logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: nil, studentID: student)
    #expect(model.isSkipDemo)
    #expect(model.currentDay?.date == (try Date("2026-12-23T00:00:00Z", strategy: .iso8601)))
    model.beginDaySkip()
    model.skipSession.reason = "rest"
    await model.submitDaySkip(coach: "Coach")
    await model.demoDecision(.approved)
    #expect(model.currentDay?.date == (try Date("2026-12-30T00:00:00Z", strategy: .iso8601)))
    #expect(model.skipSession.toast == StudentStrings.replacing(.skipSkipped, values: ["D2"]))
  }

  @Test func allSkippedAdvancesToNextPlan() async throws {
    let fixture = HandoffWorkoutFixture()
    let current = fixture.current.updatingDates { day in
      var day = day.replacingCompletion(completedAt: nil, source: nil)
      day.skip = DaySkip(id: UUID(), status: .approved, reason: "rest", requestedAt: .now)
      return day
    }
    let repo = HandoffWorkoutRepository(current: current, upcoming: fixture.upcoming)
    let model = TodayWorkoutViewModel(plans: repo, logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: nil, studentID: student)
    #expect(model.currentDay?.id == fixture.upcoming.days.first?.id)
  }

  @Test func approvalSurvivesDisabledFlagAndDateMove() throws {
    let original = try plan()
    let first = original.days[0]
    let skip = DaySkip(id: UUID(), status: .approved, reason: "rest", requestedAt: .now)
    var plan = original.settingSkip(skip, for: first.id)
    plan.daySkipEnabled = false
    let moved = plan.updatingDates {
      $0.moving(to: $0.date.addingTimeInterval(86400), coach: $0.date)
    }
    #expect(moved.days[0].skip == skip)
    #expect(moved.days[0].completedAt == nil)
    let page = TrainingSequenceLayout.page(
      days: moved.days, selectedDayID: nil, defaultDayID: first.id)
    #expect(page.currentSelection == original.days[3].id)
    var trigger = StudentTrainingPlanRefreshTrigger()
    trigger.handlePushRoute(.chatMessage(conversationID: UUID()))
    #expect(trigger.revision == 0)
    #expect(trigger.chatRevision == 1)
  }
}

extension DaySkipTests {
  @Test func reasonLimitMatchesServerUnicodeScalars() throws {
    let session = DaySkipSession()
    session.open(try plan().days[0])
    session.reason = String(repeating: "🇬🇧", count: 101)
    #expect(session.reason.unicodeScalars.count == 200)
  }

  @Test func approvalCanChangeTheServerCurrentPlan() async throws {
    let fixture = HandoffWorkoutFixture()
    var plan = fixture.current
    let id = try #require(StudentPlanSequence.cursorDay(in: plan)?.id)
    let pending = DaySkip(id: UUID(), status: .pending, reason: "rest", requestedAt: .now)
    plan = plan.settingSkip(pending, for: id)
    plan.daySkipEnabled = true
    let repo = HandoffWorkoutRepository(current: plan, upcoming: fixture.upcoming)
    let model = TodayWorkoutViewModel(plans: repo, logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: nil, studentID: student)
    #expect(model.currentDay?.id == id)
    var approved = pending
    approved.status = .approved
    await repo.publishApproval(plan.settingSkip(approved, for: id))
    await model.refreshCurrentPlan(dayID: id, studentID: student)
    #expect(model.currentDay?.id == fixture.upcoming.days.first?.id)
    #expect(model.skipSession.toast != nil)
  }

  @Test func editableUpcomingPlanRespectsTheSameDateCutoff() async {
    let fixture = HandoffWorkoutFixture()
    var upcoming = fixture.upcoming
    upcoming.daySkipEnabled = true
    let repo = HandoffWorkoutRepository(current: fixture.current, upcoming: upcoming)
    let model = TodayWorkoutViewModel(plans: repo, logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: nil, studentID: student)
    await model.browseAdjacentPlan(forward: true)
    #expect(model.daySkipAction(bound: true, at: .distantFuture) == .request)
    #expect(model.daySkipAction(bound: true, at: .distantPast) == nil)
  }
}

extension HandoffWorkoutRepository {
  func publishApproval(_ old: StudentPlanView) {
    additionalPlan = old
    advance()
  }
}

extension DaySkipTests {
  @Test func disabledAndLegacyPresentation() async throws {
    let initial = try plan()
    let id = initial.days[0].id
    let pending = DaySkip(id: UUID(), status: .pending, reason: "rest", requestedAt: .now)
    var plan = initial.settingSkip(pending, for: id)
    plan.daySkipEnabled = false
    let repo = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let model = TodayWorkoutViewModel(plans: repo, logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: nil, studentID: student)
    #expect(model.daySkipAction(bound: true) == nil)
    #expect(model.weekDays.first?.skip == nil)
    #expect(model.currentDay?.id == id)
    #expect(model.canWrite(plan.days[0]))
  }

  @Test func offlineApprovalRetainsCursorAndBadge() async throws {
    let directory = URL.temporaryDirectory.appending(path: student.uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let cache = StudentPlanCache(directory: directory)
    let plan = StudentDemoSeed.daySkipPlan()
    let first = plan.days[1]
    let approved = DaySkip(id: UUID(), status: .approved, reason: "rest", requestedAt: .now)
    try await cache.save(plan: plan.settingSkip(approved, for: first.id), studentID: student)
    let api = APIClient { _ in throw URLError(.notConnectedToInternet) }
    let repo = BackendStudentPlanRepository(
      api: api, session: SkipSessionReader(), cache: StudentPlanCache(directory: directory))
    let model = TodayWorkoutViewModel(plans: repo, logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: nil, studentID: student)
    #expect(model.currentDay?.id == plan.days[4].id)
    #expect(model.weekDays.first { $0.id == first.id }?.skip?.status == .approved)
    #expect(
      !TrainingSequenceLayout.isBehind(
        model.weekDays[1], today: plan.days[4].date, calendar: calendar))
  }

  @Test func skipLabelsMatchUpdateInEveryLanguage() {
    for (language, ask, send) in [
      ("zh-Hans", "跳过这天", "发给教练"), ("zh-Hant", "跳過這天", "發給教練"),
      ("en", "Skip this day", "Send to coach"),
    ] {
      let locale = Locale(identifier: language)
      let caption = StudentStrings.fixtureName(.skipCaption, locale: locale)
      #expect(StudentStrings.fixtureName(.skipRequest, locale: locale) == ask)
      #expect(StudentStrings.fixtureName(.skipSend, locale: locale) == send)
      #expect(caption.contains(ask) && caption.contains(send))
    }
  }
}

private struct SkipSessionReader: SessionStateReader {
  func accessToken() async throws -> String { "test" }
  func currentUser() async throws -> User { StudentDemoSeed.coachedStudent }
}

extension DaySkipTests {
  @Test func successfulMutationIsImmediatelyCached() async throws {
    let account = StudentDemoSeed.studentID
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let cache = StudentPlanCache(directory: directory)
    let plan = StudentDemoSeed.daySkipPlan()
    let id = plan.days[1].id
    try await cache.save(plan: plan, studentID: account)
    let api = APIClient { request in
      if request.httpMethod == "DELETE" { return APIResponse(data: Data(), statusCode: 204) }
      let body = """
        {"skip":{"id":"\(UUID())","status":"pending","reason":"rest",
        "requested_at":"2026-12-30T10:00:00Z","decided_at":null}}
        """
      return APIResponse(data: Data(body.utf8), statusCode: 201)
    }
    let repo = BackendStudentPlanRepository(api: api, session: SkipSessionReader(), cache: cache)
    let pending = try await repo.requestSkip(
      dayID: id, studentID: account, clientID: UUID(), reason: "rest")
    #expect(pending?.status == .pending)
    #expect(await cache.loadPlan(studentID: account)?.days[1].skip == pending)
    try await repo.removeSkip(dayID: id, studentID: account)
    let restored = try #require(await cache.loadPlan(studentID: account))
    #expect(restored.days[1].skip == nil)
    #expect(restored.daySkipEnabled)
  }
}

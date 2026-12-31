import CoreModels
import Foundation
import Networking
import RepositoryContracts
import Testing

@testable import StudentKit

extension DaySkipTests {
  @Test func emptyStateCountsOnlyCompletedSessions() throws {
    let seed = try plan()
    let skip = DaySkip(id: UUID(), status: .approved, reason: "rest", requestedAt: .now)
    let partial = StudentPlanView(
      cycleID: seed.cycleID, weekIndex: 3, startDate: seed.startDate,
      endDate: seed.startDate.addingTimeInterval(35 * 86400),
      days: Array(seed.days.prefix(2))
    ).settingSkip(skip, for: seed.days[0].id)
    #expect(
      TrainingEmptyStatePresentation.resolve(plan: partial, now: .distantFuture)
        == .nextWeek(week: 4, completedSessions: 1))
    let skipped = partial.updatingDates { day in
      var day = day.replacingCompletion(completedAt: nil, source: nil)
      day.skip = skip
      return day
    }
    #expect(TrainingEmptyStatePresentation.resolve(plan: skipped) == .firstPlan)
  }
}

extension DaySkipTests {
  @Test func queuedSetWinsOverLateApprovalOnExplicitReload() async throws {
    let seed = try plan()
    let day = seed.days[0]
    var skip = DaySkip(id: UUID(), status: .pending, reason: "rest", requestedAt: .now)
    let plan = StudentPlanView(
      cycleID: seed.cycleID, daySkipEnabled: true, weekIndex: 3, startDate: day.date,
      days: [day]
    ).settingSkip(skip, for: day.id)
    let store = TestStudentPlanStore(seed: [student: plan])
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) { _ in
      throw URLError(.notConnectedToInternet)
    }
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: store),
      logs: InMemoryStudentTrainingLogRepository(), setSyncQueue: queue)
    await model.load(dayID: nil, studentID: student)
    #expect(await model.commitSet(rowIndex: 0))
    skip.status = .approved
    let approved = plan.settingSkip(skip, for: day.id)
    await store.savePublishedProjection(approved, forStudent: student)
    await model.refreshCurrentPlan(dayID: day.id, studentID: student)
    #expect(model.currentDay?.skip == nil)
    #expect(model.trainingEmptyState == nil)
    #expect(model.canWrite(day))
    model.applyPlanProjection(approved)
    #expect(model.planProjection?.days.first?.skip == nil)
  }
}

extension DaySkipTests {
  @Test func restoreRecomputesFutureDefaultWithoutMovingSelection() async throws {
    let initial = try plan()
    let first = initial.days[0].id
    let skipped = initial.settingSkip(
      DaySkip(id: UUID(), status: .approved, reason: "rest", requestedAt: .now), for: first)
    let repo = InMemoryStudentPlanRepository(
      store: TestStudentPlanStore(seed: [student: skipped]), demoDaySkip: true)
    let before = initial.startDate.addingTimeInterval(-86400)
    let model = TodayWorkoutViewModel(
      plans: repo, logs: InMemoryStudentTrainingLogRepository(), now: { before })
    await model.load(dayID: nil, studentID: student)
    #expect(model.defaultDayID == initial.days[3].id)
    await model.load(dayID: first, studentID: student)
    await model.removeDaySkip()
    #expect(model.currentDay?.id == first)
    #expect(model.daySkipAction(bound: true) == .request)
    await model.refreshCurrentPlan(dayID: first, studentID: student)
    #expect(model.defaultDayID == first)
    await model.load(dayID: initial.days[3].id, studentID: student)
    #expect(model.daySkipAction(bound: true) == nil)
  }
}

extension DaySkipTests {
  @Test(arguments: [false, true])
  func removingLastRecordRestoresRequest(warmup: Bool) async throws {
    let plan = try plan()
    let repo = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let model = TodayWorkoutViewModel(plans: repo, logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: nil, studentID: student)
    let exercise = plan.days[0].exercises[0].id
    if warmup {
      _ = model.addWarmupSet(exerciseID: exercise)
    } else {
      model.addExtraSet(exerciseID: exercise)
    }
    let index = try #require(model.currentDrafts?.firstIndex(where: { $0.isExtra }))
    model.updateWeight(rowIndex: index, weight: 60)
    model.updateReps(rowIndex: index, reps: 3)
    #expect(await model.commitSet(rowIndex: index))
    #expect(model.daySkipAction(bound: true) == nil)
    let row = try #require(model.currentDrafts?[index])
    #expect(await model.removeStudentRow(id: row.id))
    #expect(model.daySkipAction(bound: true) == .request)
  }
}

actor SkipPlans: StudentPlanRepository, DaySkipRepository {
  var current: StudentPlanView
  var other: StudentPlanView?
  init(_ current: StudentPlanView, other: StudentPlanView? = nil) {
    self.current = current
    self.other = other
  }
  func disableSkip() { current.daySkipEnabled = false }
  private var gate: SkipGate?
  private(set) var reads = 0
  func pause(_ gate: SkipGate, returning plan: StudentPlanView) {
    current = plan
    self.gate = gate
  }

  func fetchCurrentPlan(studentID: UUID) async throws -> StudentPlanView? {
    reads += 1
    let result = current
    if let gate {
      self.gate = nil
      await gate.pause()
    }
    return result
  }
  func fetchPlan(id: UUID, studentID: UUID) async throws -> StudentPlanView? {
    if let gate {
      self.gate = nil
      await gate.pause()
    }
    return current.cycleID == id ? current : other
  }
  func fetchCycleDays(studentID: UUID) async throws -> [StudentPlanDay] { current.days }
  func requestSkip(dayID: UUID, studentID: UUID, clientID: UUID, reason: String)
    async throws -> DaySkip?
  {
    throw APIError.httpStatus(409, Data(#"{"error":"DAY_HAS_RECORDS"}"#.utf8))
  }
  func removeSkip(dayID: UUID, studentID: UUID) async throws {
    other = other?.settingSkip(nil, for: dayID)
  }
}

extension DaySkipTests {
  @Test(arguments: [false, true])
  func conflictMergesRemoteSetAndPreservesEdits(disabled: Bool) async throws {
    let initial = try plan()
    let logs = InMemoryStudentTrainingLogRepository()
    let repo = SkipPlans(initial)
    let model = TodayWorkoutViewModel(plans: repo, logs: logs)
    await model.load(dayID: nil, studentID: student)
    model.updateWeight(rowIndex: 1, weight: 77)
    model.beginDaySkip()
    model.skipSession.reason = "rest"
    let day = initial.days[0]
    let saved = try await logs.recordSet(
      StudentSetLog(
        id: UUID(), studentID: student, planExerciseID: day.exercises[0].id, setIndex: 0,
        loggedAt: day.date, weightKg: 85, reps: 4, completed: true))
    if disabled { await repo.disableSkip() }
    await model.submitDaySkip(coach: "Coach")
    #expect(model.skipSession.draft == nil)
    #expect(model.currentDrafts?.first?.loggedSetID == saved.id)
    #expect(model.currentDrafts?.first?.actualWeight == 85)
    #expect(model.currentDrafts?[1].actualWeight == 77)
  }
}

extension DaySkipTests {
  @Test func approvalRefreshesOtherDayWithoutLeavingCycle() async throws {
    let fixture = HandoffWorkoutFixture()
    let id = try #require(StudentPlanSequence.cursorDay(in: fixture.current)?.id)
    let other = try #require(fixture.current.days.first { $0.id != id })
    var skip = DaySkip(id: UUID(), status: .pending, reason: "rest", requestedAt: .now)
    var plan = fixture.current.settingSkip(skip, for: id)
    plan.daySkipEnabled = true
    let repo = HandoffWorkoutRepository(current: plan, upcoming: fixture.upcoming)
    let model = TodayWorkoutViewModel(plans: repo, logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: other.id, studentID: student)
    skip.status = .approved
    await repo.publishApproval(plan.settingSkip(skip, for: id))
    await model.refreshCurrentPlan(dayID: other.id, studentID: student)
    #expect(model.currentDay?.id == other.id)
    #expect(model.skipStatus(for: id) == .approved)
    #expect(model.skipSession.toast == nil)
  }
}

extension DaySkipTests {
  @Test(arguments: [false, true])
  func skipDoesNotChangeReceiptPositions(upcoming: Bool) async throws {
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    let request = BindRequest(
      id: UUID(), studentId: student, coachId: UUID(), coachDisplayName: "Coach",
      status: .accepted, submittedAt: .distantPast, respondedAt: .distantPast,
      expiredAt: .distantPast)
    session.connect(studentID: student, request: request)
    session.receive([], hasHistory: false)
    let seed = try plan()
    let last = try #require(seed.days.last)
    let skip = DaySkip(id: UUID(), status: .approved, reason: "rest", requestedAt: .now)
    let base = HandoffWorkoutFixture().upcoming
    if upcoming {
      session.receive(
        [
          .init(
            id: base.cycleID, name: "Current", status: .current, days: base.days)
        ],
        hasHistory: true)
      session.acceptAll(studentID: student, binding: request.id)
    }
    for (index, approved) in [true, false, true].enumerated() {
      let detail = seed.settingSkip(approved ? skip : nil, for: last.id)
      var current = upcoming ? base : detail
      var entries: [StudentPlanHandoff.Entry] = []
      if upcoming {
        entries.append(
          .init(
            id: current.cycleID, name: "Current", weeks: 4, completedTrainingDays: 0,
            totalTrainingDays: current.days.count, status: .current))
      }
      entries.append(
        .init(
          id: detail.cycleID, name: "Plan", weeks: 4, completedTrainingDays: 2,
          totalTrainingDays: approved ? 4 : 5, status: upcoming ? .upcoming : .current))
      current.handoff = .init(currentPlanID: current.cycleID, plans: entries)
      await session.receive(
        WorkoutPlanLoad(plan: current), records: nil, repository: SkipPlans(current, other: detail))
      #expect(session.ready)
      _ = await session.presentIfNeeded(eligible: true)
      if index == 0 {
        #expect(session.presented?.receipt.count == 5)
        #expect(session.presented?.receipt.last == PlanNotice.Position(last))
        session.accept()
      } else {
        #expect(session.presented == nil)
      }
      _ = await session.presentIfNeeded(eligible: false)
    }
  }
}

extension DaySkipTests {
  @Test func zeroTotalPastPlanCanBeBrowsedAndRestored() async throws {
    let fixture = HandoffWorkoutFixture()
    let day = try plan().days[0]
    let old = StudentPlanView(
      cycleID: UUID(), weekIndex: 3, startDate: day.date, publishedAt: day.date,
      days: [day]
    ).settingSkip(
      DaySkip(id: UUID(), status: .approved, reason: "rest", requestedAt: .now), for: day.id)
    var current = fixture.upcoming
    current.handoff = .init(
      currentPlanID: current.cycleID,
      plans: [
        .init(
          id: old.cycleID, name: "A", weeks: 3, completedTrainingDays: 0,
          totalTrainingDays: 0, status: .past),
        .init(
          id: current.cycleID, name: "B", weeks: 3, completedTrainingDays: 0,
          totalTrainingDays: current.days.count, status: .current),
      ])
    let repo = SkipPlans(current, other: old)
    let model = TodayWorkoutViewModel(plans: repo, logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: nil, studentID: student)
    #expect(model.adjacentPlan(forward: false)?.id == old.cycleID)
    await model.browseAdjacentPlan(forward: false)
    #expect(model.currentDay?.id == day.id)
    #expect(model.browsingPastPlan)
    #expect(model.daySkipAction(bound: false) == nil)
    #expect(model.daySkipAction(bound: true) == .restore)
    await model.removeDaySkip()
    #expect(await repo.other?.days.first?.skip == nil)
    #expect(model.currentDay?.skip == nil)
    #expect(model.daySkipAction(bound: true) == nil)
  }
}

actor SkipGate {
  var start: CheckedContinuation<Void, Never>?
  var finish: CheckedContinuation<Void, Never>?
  func pause() async {
    start?.resume()
    await withCheckedContinuation { finish = $0 }
  }
  func wait() async {
    if finish == nil { await withCheckedContinuation { start = $0 } }
  }
  func release() { finish?.resume() }
}

extension DaySkipTests {
  @Test func slowSelectionCannotStrandSkipDraft() async throws {
    let initial = try plan()
    let repo = SkipPlans(initial)
    let model = TodayWorkoutViewModel(plans: repo, logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: nil, studentID: student)
    let gate = SkipGate()
    await repo.pause(gate, returning: initial)
    let next = initial.days[3].id
    let navigation = Task { await model.load(dayID: next, studentID: student) }
    await gate.wait()
    await model.refreshCurrentPlanIfAllowed(
      dayID: initial.days[0].id, studentID: student, at: .now, fromChat: true)
    #expect(await repo.reads == 2)
    model.beginDaySkip()
    #expect(model.skipSession.draft == nil)
    model.skipSession.cancel()
    await gate.release()
    await navigation.value
    model.beginDaySkip()
    model.skipSession.reason = "rest"
    let draft = try #require(model.skipSession.draft)
    await model.refreshCurrentPlan(dayID: nil, studentID: student)
    #expect(model.currentDay?.id == next)
    #expect(model.skipSession.draft?.id == draft.id)
    #expect(model.skipSession.reason == "rest")
    await model.submitDaySkip(coach: "Coach")
    #expect(model.skipSession.draft == nil)
  }

  @Test func interactionDuringApprovalDefersSelection() async throws {
    let initial = try plan()
    let first = initial.days[0].id
    var skip = DaySkip(id: UUID(), status: .pending, reason: "rest", requestedAt: .now)
    let repo = SkipPlans(initial.settingSkip(skip, for: first))
    let model = TodayWorkoutViewModel(plans: repo, logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: nil, studentID: student)
    let gate = SkipGate()
    skip.status = .approved
    await repo.pause(gate, returning: initial.settingSkip(skip, for: first))
    let refresh = Task { await model.refreshCurrentPlan(dayID: first, studentID: student) }
    await gate.wait()
    model.invalidatePlanNavigation()
    model.updateWeight(rowIndex: 0, weight: 91)
    await gate.release()
    await refresh.value
    #expect(model.currentDay?.id == first)
    #expect(model.canResumeSkipRefresh)
    #expect(model.currentDrafts?.first?.actualWeight == 91)
    #expect(model.skipSession.toast == nil)
    #expect(await model.commitSet(rowIndex: 0))
    await model.refreshCurrentPlan(dayID: first, studentID: student)
    #expect(model.currentDay?.id == first)
    #expect(model.skipStatus(for: first) == nil)
  }
}

extension DaySkipTests {
  @Test func chatBurstRunsOneCatchup() async throws {
    let plan = try plan()
    let repo = SkipPlans(plan)
    let model = TodayWorkoutViewModel(plans: repo, logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: nil, studentID: student)
    let gate = SkipGate()
    await repo.pause(gate, returning: plan)
    func chat() async {
      await model.refreshCurrentPlanIfAllowed(
        dayID: model.currentDay?.id, studentID: student, at: .now, fromChat: true)
    }
    let first = Task { await chat() }
    await gate.wait()
    for _ in 0..<5 { await chat() }
    #expect(await repo.reads == 2)
    await gate.release()
    await first.value
    #expect(await repo.reads == 3)
    var disabled = plan
    disabled.daySkipEnabled = false
    model.applyPlanProjection(disabled)
    await chat()
    #expect(await repo.reads == 3)
  }
}

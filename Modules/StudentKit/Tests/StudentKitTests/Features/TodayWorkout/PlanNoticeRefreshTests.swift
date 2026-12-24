import CoreModels
import Foundation
import Networking
import Testing

@testable import StudentKit

extension PlanNoticeSessionTests {
  @Test(arguments: [2, 3])
  func silentBaselineDistinguishesAnAppendFromAnInsertion(last: Int) async throws {
    let repository = NoticeRepository(fixture: HandoffWorkoutFixture())
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    session.connect(studentID: student, request: binding())
    let model = TodayWorkoutViewModel(
      plans: repository, logs: InMemoryStudentTrainingLogRepository(completeHistory: true))
    model.planNotices = session
    await repository.publish([1, last])
    await model.load(dayID: nil, studentID: student)
    await model.refreshCurrentPlan(dayID: nil, studentID: student)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented == nil)
    #expect(await repository.details == 1)
    await repository.publish([1, 2, 3])
    await model.refreshCurrentPlan(dayID: nil, studentID: student)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented?.days.map(\.dayOfWeek) == (last == 2 ? [3] : nil))
    #expect(await repository.details == 2)
  }

  @Test func failedBaselineWaitsForAllDetailsBeforeWriting() async throws {
    let fixture = HandoffWorkoutFixture()
    let repository = NoticeRepository(fixture: fixture)
    let store = PlanNoticeStore(defaults: nil)
    let request = binding()
    let session = PlanNoticeSession(store: store)
    let key = "meetpr.planNotice.\(student).\(request.id)"
    session.connect(studentID: student, request: request)
    let model = TodayWorkoutViewModel(
      plans: repository, logs: InMemoryStudentTrainingLogRepository(completeHistory: true))
    model.planNotices = session
    await repository.publish([1, 2], unavailable: true)
    await model.load(dayID: nil, studentID: student)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented == nil)
    #expect(store[key] == nil)
    await repository.publish([1, 2])
    await model.refreshCurrentPlan(dayID: nil, studentID: student)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented == nil)
    #expect(store[key]?[fixture.upcoming.cycleID]?.last?.weekday == 2)
    #expect(await repository.details == 2)
  }
}

extension PlanNoticeSessionTests {
  private func publication(_ id: UUID, updated: Double, published: Double = 1) -> PlanDTO {
    PlanDTO(
      id: id, coachID: coach, traineeID: student, name: "Plan", startDate: .distantPast,
      endDate: .distantFuture, planWeeks: 2, source: .coach, status: .published,
      publishedAt: Date(timeIntervalSince1970: published), createdAt: .distantPast,
      updatedAt: Date(timeIntervalSince1970: updated))
  }

  @Test(arguments: [true, false])
  func offlineTrainingPreservesFirstLoadSilenceAfterRetry(firstLoad: Bool) async throws {
    let fixture = HandoffWorkoutFixture()
    let repository = NoticeRepository(fixture: fixture)
    await repository.publish([1, 2])
    let current = fixture.current.cycleID
    let next = fixture.upcoming.cycleID
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    let request = binding()
    session.connect(studentID: student, request: request)
    if !firstLoad {
      session.receive(
        [.init(id: current, name: "Current", status: .current, days: fixture.current.days)],
        hasHistory: false)
    }
    session.invalidate()
    let log = StudentSetLog(
      id: UUID(), studentID: student, planExerciseID: UUID(), setIndex: 0,
      loggedAt: Date(timeIntervalSince1970: 10), weightKg: nil, reps: 1, completed: true)
    session.recorded(log, binding: request.id)
    let plan = try await repository.fetchCurrentPlan(studentID: student)
    let load = WorkoutPlanLoad(
      plan: plan,
      publications: [
        current: publication(current, updated: 10), next: publication(next, updated: 11),
      ])
    let records = StudentWorkoutLogs(planned: [log], added: [], isCompleteLedger: true)
    await repository.publish([1, 2], unavailable: true)
    await session.receive(load, records: records, repository: repository)
    #expect(session.presented == nil)
    await repository.publish([1, 2])
    await session.receive(load, records: records, repository: repository)
    _ = await session.presentIfNeeded(eligible: true)
    if firstLoad {
      #expect(session.presented == nil)
    } else {
      #expect(session.presented?.planID == next)
      session.accept()
    }
    _ = await session.presentIfNeeded(eligible: false)
    #expect(await session.presentIfNeeded(eligible: true) == false)
  }

  @Test func sameCountWithNewTimestampLoadsExactlyOncePerVersion() async throws {
    let fixture = HandoffWorkoutFixture()
    let repository = NoticeRepository(fixture: fixture)
    let current = fixture.current.cycleID
    let next = fixture.upcoming.cycleID
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    session.connect(studentID: student, request: binding())
    for version in [1, 1, 2, 2] {
      await repository.publish([1, version + 1])
      let plan = try await repository.fetchCurrentPlan(studentID: student)
      await session.receive(
        WorkoutPlanLoad(
          plan: plan,
          publications: [
            current: publication(current, updated: 1),
            next: publication(next, updated: Double(version)),
          ]), records: .init(planned: [], added: [], isCompleteLedger: true), repository: repository
      )
      _ = await session.presentIfNeeded(eligible: true)
      #expect(await repository.details == version)
      #expect(session.presented?.days.map(\.dayOfWeek) == (version == 1 ? nil : [3]))
    }
  }
}

extension PlanNoticeSessionTests {
  @Test func offlineTrainingDoesNotCrossBindingsOrHideUnseenPlans() async {
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    let first = binding()
    let time = Date(timeIntervalSince1970: 10)
    session.connect(studentID: student, request: first)
    session.acceptAll(studentID: student, binding: first.id)
    let day = StudentPlanDay(id: UUID(), date: time, exercises: [])
    let plan = PlanNotice.Plan(
      id: UUID(), name: "New", status: .current, days: [day], updatedAt: time)
    let second = binding()
    session.connect(studentID: student, request: second)
    session.receive([plan], hasHistory: false)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented?.planID == plan.id)
    session.invalidate()
    session.acceptAll(studentID: student, binding: second.id)
    let later = PlanNotice.Plan(
      id: UUID(), name: "Unseen", status: .upcoming, days: [day], updatedAt: .distantPast)
    session.receive([plan, later], hasHistory: true)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented?.planID == later.id)
  }

  @Test func offlineQuickLogLeavesUnseenPlansPending() async throws {
    let fixture = try await makeQuickLogFixture(logs: InMemoryStudentTrainingLogRepository())
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    let request = BindRequest(
      id: UUID(), studentId: fixture.studentID, coachId: coach, coachDisplayName: "Coach",
      status: .accepted, submittedAt: .distantPast, respondedAt: .distantPast,
      expiredAt: .distantPast)
    session.connect(studentID: fixture.studentID, request: request)
    session.receive([], hasHistory: false)
    session.invalidate()
    fixture.viewModel.planNotices = session
    let log = makeQuickLogTestPlan(drafts: fixture.drafts)
    #expect(log.loggedAt > quickLogNow.addingTimeInterval(3600))
    #expect(await fixture.viewModel.quickLog(plan: log) == .completed)
    let plan = PlanNotice.Plan(
      id: UUID(), name: "Later", status: .current, days: [fixture.day],
      updatedAt: quickLogNow.addingTimeInterval(3600))
    session.receive([plan], hasHistory: true)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented?.planID == plan.id)
  }
}

extension PlanNoticeSessionTests {
  @Test func offlineFirstLogSilentlyReceivesAnExistingPlanEditedAfterTraining() async {
    let store = PlanNoticeStore(defaults: nil)
    let session = PlanNoticeSession(store: store)
    let request = binding()
    session.connect(studentID: student, request: request)
    let time = Date(timeIntervalSince1970: 10)
    let log = StudentSetLog(
      id: UUID(), studentID: student, planExerciseID: UUID(), setIndex: 0,
      loggedAt: time, weightKg: 60, reps: 1, completed: true)
    session.recorded(log, binding: request.id)
    let day = StudentPlanDay(id: UUID(), weekNumber: 4, dayOfWeek: 3, date: time, exercises: [])
    let edited = PlanNotice.Plan(
      id: UUID(), name: "Renamed", status: .current, days: [day],
      updatedAt: time.addingTimeInterval(1))
    session.receive([edited], hasHistory: true)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented == nil)
    let receipt = store["meetpr.planNotice.\(student).\(request.id)"]?[edited.id]
    #expect(receipt?.last == PlanNotice.Position(day))
    #expect(receipt?.updatedAt == edited.updatedAt)
  }

  @Test func existingReceiptStillShowsAnExtensionAfterOfflineTraining() async {
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    let request = binding()
    session.connect(studentID: student, request: request)
    let time = Date(timeIntervalSince1970: 10)
    let day = StudentPlanDay(id: UUID(), weekNumber: 4, date: time, exercises: [])
    let original = PlanNotice.Plan(
      id: UUID(), name: "Plan", status: .current, days: [day], updatedAt: .distantPast)
    session.receive([original], hasHistory: true)
    session.invalidate()
    session.acceptAll(studentID: student, binding: request.id)
    let added = StudentPlanDay(id: UUID(), weekNumber: 5, date: .distantFuture, exercises: [])
    let extended = PlanNotice.Plan(
      id: original.id, name: original.name, status: .current, days: [day, added],
      updatedAt: time.addingTimeInterval(1))
    session.receive([extended], hasHistory: true)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented?.kind == .extended)
    #expect(session.presented?.days == [added])
  }
}

extension PlanNoticeSessionTests {
  @Test(arguments: ["edited", "backfilled", "added", "filled", "before"])
  func bindingHistoryCountsAnyStudentLogOnTheBindingDate(kind: String) async throws {
    let repository = NoticeRepository(fixture: HandoffWorkoutFixture())
    await repository.clearCompletions()
    let current = try #require(try await repository.fetchCurrentPlan(studentID: student))
    let midnight = WorkoutDatePolicy.deviceCalendar.startOfDay(
      for: Date(timeIntervalSince1970: 864000))
    let request = BindRequest(
      id: UUID(), studentId: student, coachId: coach, status: .accepted,
      submittedAt: midnight, respondedAt: midnight.addingTimeInterval(18 * 3600),
      expiredAt: .distantFuture)
    let time = midnight.addingTimeInterval(kind == "before" ? -1 : kind == "edited" ? 70000 : 43200)
    let log = StudentSetLog(
      id: UUID(), studentID: student, planExerciseID: UUID(), setIndex: 0, loggedAt: time,
      weightKg: 60, reps: 3, completed: kind != "edited", filledBy: kind == "filled" ? "hold" : nil)
    let added = StudentAddedSetLog(
      id: UUID(), studentID: student, exerciseID: UUID(), setIndex: 0,
      loggedAt: time, weightKg: 60, reps: 3, completed: false)
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    session.connect(studentID: student, request: request)
    await session.receive(
      WorkoutPlanLoad(plan: current),
      records: .init(
        planned: kind == "added" ? [] : [log], added: kind == "added" ? [added] : [],
        isCompleteLedger: true), repository: repository)
    #expect(session.ready)
    _ = await session.presentIfNeeded(eligible: true)
    #expect((session.presented != nil) == (kind == "filled" || kind == "before"))
  }

  @Test func incompleteLedgerCannotInitializeEvenAfterOfflineTraining() async throws {
    let repository = NoticeRepository(fixture: HandoffWorkoutFixture())
    await repository.clearCompletions()
    let current = try #require(try await repository.fetchCurrentPlan(studentID: student))
    let store = PlanNoticeStore(defaults: nil)
    let session = PlanNoticeSession(store: store)
    let request = binding()
    session.connect(studentID: student, request: request)
    let key = "meetpr.planNotice.\(student).\(request.id)"
    for available in [true, false] {
      if !available {
        session.acceptAll(studentID: student, binding: request.id)
      }
      await session.receive(
        WorkoutPlanLoad(plan: current),
        records: .init(
          planned: [], added: [], isAuthoritative: available, isCompleteLedger: !available),
        repository: repository)
      _ = await session.presentIfNeeded(eligible: true)
      #expect(!session.ready)
      #expect(session.presented == nil)
      #expect(store[key] == nil)
    }
    await session.receive(
      WorkoutPlanLoad(plan: current),
      records: .init(planned: [], added: [], isCompleteLedger: true), repository: repository)
    #expect(session.ready)
  }
}

extension PlanNoticeSessionTests {
  @Test func firstSilentReceiptClearsTrainingFlagAcrossRelaunch() async {
    let store = PlanNoticeStore(defaults: nil)
    let request = binding()
    let time = Date(timeIntervalSince1970: 10)
    let key = "meetpr.planNotice.\(student).\(request.id)"
    let offline = PlanNoticeSession(store: store)
    offline.connect(studentID: student, request: request)
    offline.acceptAll(studentID: student, binding: request.id)
    #expect(store[state: key].trainedBeforeSetup)
    let cold = PlanNoticeSession(store: store)
    cold.connect(studentID: student, request: request)
    let day = StudentPlanDay(id: UUID(), date: time, exercises: [])
    let current = PlanNotice.Plan(
      id: UUID(), name: "Current", status: .current, days: [day], updatedAt: time)
    cold.receive([current], hasHistory: true)
    #expect(store[key]?[current.id]?.last == PlanNotice.Position(day))
    #expect(!store[state: key].trainedBeforeSetup)
    let reopened = PlanNoticeSession(store: store)
    reopened.connect(studentID: student, request: request)
    let unseen = PlanNotice.Plan(
      id: UUID(), name: "Unseen", status: .upcoming, days: [day], updatedAt: time)
    reopened.receive([current, unseen], hasHistory: true)
    _ = await reopened.presentIfNeeded(eligible: true)
    #expect(reopened.presented?.planID == unseen.id)
  }

  @Test func offlineResultSurvivesRelaunchAndIsConsumedOnce() async throws {
    let name = "PlanNoticeTests-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let request = binding()
    let time = Date(timeIntervalSince1970: 10)
    let day = StudentPlanDay(id: UUID(), date: time, exercises: [])
    let pending = PlanNotice.Plan(
      id: UUID(), name: "Pending", status: .current, days: [day], updatedAt: time)
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: defaults))
    session.connect(studentID: student, request: request)
    session.receive([pending], hasHistory: false)
    session.invalidate()
    let log = StudentSetLog(
      id: UUID(), studentID: student, planExerciseID: UUID(), setIndex: 0, loggedAt: time,
      weightKg: 60, reps: 1, completed: true)
    session.recorded(log, binding: request.id)
    let cold = PlanNoticeSession(store: PlanNoticeStore(defaults: defaults))
    cold.connect(studentID: student, request: request)
    let later = PlanNotice.Plan(
      id: UUID(), name: "Later", status: .upcoming, days: [day],
      updatedAt: time.addingTimeInterval(1))
    cold.receive([pending, later], hasHistory: true)
    _ = await cold.presentIfNeeded(eligible: true)
    #expect(cold.presented?.planID == later.id)
    cold.accept()
    let reopened = PlanNoticeSession(store: PlanNoticeStore(defaults: defaults))
    reopened.connect(studentID: student, request: request)
    reopened.receive([pending, later], hasHistory: true)
    _ = await reopened.presentIfNeeded(eligible: true)
    #expect(reopened.presented == nil)
    let unseen = PlanNotice.Plan(
      id: UUID(), name: "Unseen", status: .upcoming, days: [day], updatedAt: time)
    reopened.receive([pending, later, unseen], hasHistory: true)
    _ = await reopened.presentIfNeeded(eligible: true)
    #expect(reopened.presented?.planID == unseen.id)
  }

  private func checkedRowWithPendingPlan(queued: Bool, session: PlanNoticeSession) async throws
    -> (TodayWorkoutViewModel, PlanNotice.Plan)
  {
    let plan = StudentAddedTestPlan.unsettledDemo()
    let queue = try SetSyncQueue(
      studentID: student, storage: MemorySetSyncStorage()
    ) { .planned($0.plannedLog) }
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(
        store: TestStudentPlanStore(seed: [student: plan])),
      logs: InMemoryStudentTrainingLogRepository(), setSyncQueue: queued ? queue : nil)
    let day = plan.days[3]
    await model.load(dayID: day.id, studentID: student)
    #expect(await model.commitSet(rowIndex: 0))
    session.connect(studentID: student, request: binding())
    let pending = PlanNotice.Plan(id: UUID(), name: "Plan", status: .current, days: [day])
    session.receive([pending], hasHistory: false)
    model.planNotices = session
    return (model, pending)
  }

  @Test(arguments: [false, true])
  func editingSavedNumbersDoesNotAcceptPendingPlans(queued: Bool) async throws {
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    let (model, pending) = try await checkedRowWithPendingPlan(queued: queued, session: session)
    model.updateWeight(rowIndex: 0, weight: 65)
    model.updateReps(rowIndex: 0, reps: 4)
    model.updateRPE(rowIndex: 0, rpe: 8)
    #expect(await model.saveAllDayRow(rowIndex: 0))
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented?.planID == pending.id)
    #expect(await model.commitSet(rowIndex: 1, failed: true))
    #expect(session.presented == nil)
    #expect(await session.presentIfNeeded(eligible: true) == false)
  }

  @Test(arguments: [false, true])
  func changingACheckToFailureAcceptsKnownPlans(queued: Bool) async throws {
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    let (model, pending) = try await checkedRowWithPendingPlan(queued: queued, session: session)
    let row = try #require(model.currentDrafts?.first)
    #expect(row.completed && !row.failed)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented?.planID == pending.id)
    await model.cycleSetResult(id: row.id)
    #expect(model.currentDrafts?.first?.failed == true)
    #expect(session.presented == nil)
    #expect(await session.presentIfNeeded(eligible: true) == false)
  }
}

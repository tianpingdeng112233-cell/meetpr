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
      plans: repository, logs: InMemoryStudentTrainingLogRepository())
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
      plans: repository, logs: InMemoryStudentTrainingLogRepository())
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
  func deferredTrainingPreservesFirstLoadSilenceAfterRetry(firstLoad: Bool) async throws {
    let fixture = HandoffWorkoutFixture()
    let repository = NoticeRepository(fixture: fixture)
    await repository.publish([1, 2])
    let current = fixture.current.cycleID
    let next = fixture.upcoming.cycleID
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    let request = binding()
    session.connect(studentID: student, request: request)
    if !firstLoad { session.receive([], hasHistory: false) }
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
    let records = StudentWorkoutLogs(planned: [log], added: [])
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
          ]), records: .init(planned: [], added: []), repository: repository)
      _ = await session.presentIfNeeded(eligible: true)
      #expect(await repository.details == version)
      #expect(session.presented?.days.map(\.dayOfWeek) == (version == 1 ? nil : [3]))
    }
  }
}

extension PlanNoticeSessionTests {
  @Test func deferredTrainingDoesNotCrossBindingsOrHideLaterPublications() async {
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    let first = binding()
    let time = Date(timeIntervalSince1970: 10)
    session.connect(studentID: student, request: first)
    session.acceptAll(studentID: student, binding: first.id, at: time)
    let day = StudentPlanDay(id: UUID(), date: time, exercises: [])
    let plan = PlanNotice.Plan(
      id: UUID(), name: "New", status: .current, days: [day], updatedAt: time)
    let second = binding()
    session.connect(studentID: student, request: second)
    session.receive([plan], hasHistory: false)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented?.planID == plan.id)
    session.invalidate()
    session.acceptAll(studentID: student, binding: second.id, at: time)
    var later = plan
    later.publishedAt = time.addingTimeInterval(1)
    session.receive([later], hasHistory: true)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented?.planID == plan.id)
  }
}

extension PlanNoticeSessionTests {
  @Test func olderHandoffCannotConsumeDeferredTimeForAnUnseenPlan() async {
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    let request = binding()
    let time = Date(timeIntervalSince1970: 10)
    session.connect(studentID: student, request: request)
    session.acceptAll(studentID: student, binding: request.id, at: time)
    let day = StudentPlanDay(id: UUID(), date: time, exercises: [])
    let first = PlanNotice.Plan(
      id: UUID(), name: "Current", status: .current, days: [day], updatedAt: .distantPast)
    session.receive([first], hasHistory: true)
    let second = PlanNotice.Plan(
      id: UUID(), name: "Next", status: .upcoming, days: [day],
      updatedAt: time.addingTimeInterval(-1))
    session.receive([first, second], hasHistory: true)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented == nil)
  }

  @Test func deferredQuickLogUsesTheSubmissionTimeInsteadOfLocalNoon() async throws {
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
      updatedAt: time.addingTimeInterval(1), publishedAt: .distantPast)
    session.receive([edited], hasHistory: true)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented == nil)
    let receipt = store["meetpr.planNotice.\(student).\(request.id)"]?[edited.id]
    #expect(receipt?.last == PlanNotice.Position(day))
    #expect(receipt?.updatedAt == edited.updatedAt)
  }

  @Test func existingReceiptStillShowsAnExtensionAfterDeferredTraining() async {
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    let request = binding()
    session.connect(studentID: student, request: request)
    let time = Date(timeIntervalSince1970: 10)
    let day = StudentPlanDay(id: UUID(), weekNumber: 4, date: time, exercises: [])
    let original = PlanNotice.Plan(
      id: UUID(), name: "Plan", status: .current, days: [day], updatedAt: .distantPast)
    session.receive([original], hasHistory: true)
    session.invalidate()
    session.acceptAll(studentID: student, binding: request.id, at: time)
    let added = StudentPlanDay(id: UUID(), weekNumber: 5, date: .distantFuture, exercises: [])
    let extended = PlanNotice.Plan(
      id: original.id, name: original.name, status: .current, days: [day, added],
      updatedAt: time.addingTimeInterval(1), publishedAt: .distantPast)
    session.receive([extended], hasHistory: true)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented?.kind == .extended)
    #expect(session.presented?.days == [added])
  }
}

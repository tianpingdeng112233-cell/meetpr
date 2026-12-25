import CoreModels
import Foundation
import RepositoryContracts
import Testing

@testable import StudentKit

extension TrainingPageTests {
  @Test func finishLaterCanReturnToACompletedPreviousPlan() async throws {
    let fixture = HandoffWorkoutFixture()
    let scene = FinishLaterDemo.later
    let demo = scene.plan(from: fixture.current)
    let finished = StudentPlanView(
      cycleID: demo.cycleID, handoff: fixture.current.handoff, weekIndex: 4,
      startDate: demo.startDate,
      days: Array(demo.days.prefix(3)))
    let repository = HandoffWorkoutRepository(current: finished, upcoming: fixture.upcoming)
    await repository.advance()
    let model = TodayWorkoutViewModel(
      plans: repository,
      logs: InMemoryStudentTrainingLogRepository(seed: scene.logs(in: finished, studentID: student))
    )
    await model.load(dayID: nil, studentID: student)
    let initialID = model.currentDay?.id
    await model.browseAdjacentPlan(forward: false)
    #expect(model.browsingPastPlan)
    #expect(model.trainingEmptyState == nil)
    await model.loadBrowsingDay(finished.days[1].id)
    #expect(model.openSetCount(for: finished.days[1]) == 7)
    #expect(await model.commitSet(rowIndex: 7))
    #expect(model.openSetCount(for: finished.days[1]) == 6)
    await model.returnToCurrentPlan()
    #expect(model.currentDay?.id == initialID)
    #expect(await repository.completions == 0)
  }
}

extension TrainingPageTests {
  @Test func finishLaterCancellingOnlyResultAfterErrorAsksAgain() async throws {
    let day = plan.days[0]
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) {
      .planned($0.plannedLog)
    }
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: InMemoryStudentTrainingLogRepository(), setSyncQueue: queue)
    await model.load(dayID: day.id, studentID: student)
    let row = try #require(model.currentDrafts?.first)
    #expect(await model.commitSet(rowIndex: 0))
    try queue.completionGate.request(dayID: day.id, finishLater: true)
    await model.cycleSetResult(id: row.id)
    await model.cycleSetResult(id: row.id)
    await queue.drain()
    await model.requestFinish()
    #expect(model.finishConfirmation?.done == 0)
    #expect(!queue.completionGate.finishesLater(dayID: day.id))
    #expect(model.currentDay?.completedAt == nil)
  }

  @Test func finishLaterLateReceiptUsesTrainingTimeForHistory() async throws {
    let scene = FinishLaterDemo.later
    let demo = scene.plan(from: StudentDemoSeed.makePlanView())
    let day = demo.days[1]
    let training = try Date("2026-12-24T12:00:00Z", strategy: .iso8601)
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) {
      .planned($0.plannedLog)
    }
    var row = try #require(TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []).first)
    row.completed = true
    row.actualWeight = 120
    try queue.enqueue(
      dayID: day.id, trainingDate: day.scheduledDate, draft: row,
      recordedAt: training, loggedDate: "2026-12-24", isMakeup: true)
    let history = InMemoryE1RMRepository()
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: demo])),
      logs: InMemoryStudentTrainingLogRepository(), e1rm: history, setSyncQueue: queue,
      calendar: PlanCalendarDayIdentity.utcCalendar, now: { training.addingTimeInterval(86400) })
    await model.load(dayID: demo.days[3].id, studentID: student)
    await queue.drain()
    let points = try await history.fetchHistory(studentId: student, exerciseId: row.exerciseID)
    let events = try await history.prEvents(studentId: student, since: .distantPast)
    #expect(points.first?.computedAt == training)
    #expect(events.first?.occurredAt == training)
  }

  @Test func finishLaterAnotherSetDuringSilentRefreshPreservesBothDays() async throws {
    let demo = FinishLaterDemo.silent.plan(from: StudentDemoSeed.makePlanView())
    let store = TestStudentPlanStore(seed: [student: demo])
    let logs = RefreshingLogs()
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) {
      .planned(try await logs.recordSet($0.plannedLog))
    }
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: store), logs: logs, setSyncQueue: queue)
    await model.load(dayID: demo.days[2].id, studentID: student)
    let prior = demo.days[1]
    let silent = prior.replacingCompletion(completedAt: Date(), source: "silent")
    let server = StudentPlanView(
      cycleID: demo.cycleID, weekIndex: 4, startDate: demo.startDate,
      days: demo.days.map { $0.id == prior.id ? silent : $0 })
    await store.savePublishedProjection(server, forStudent: student)
    for row in TodayWorkoutViewModel.makeDrafts(for: prior, existingLogs: []) {
      _ = try await logs.recordSet(
        TodayWorkoutViewModel.makeLog(
          from: row, studentID: student, completed: true, failed: false, loggedAt: prior.date))
    }
    logs.onNextRead = { #expect(await model.commitSet(rowIndex: 1)) }
    #expect(await model.commitSet(rowIndex: 0))
    await queue.drain()
    #expect(model.openSetCount(for: silent) == 0)
    #expect(TrainingSetProgress(model.currentDrafts ?? []).done == 2)
    #expect(model.currentDay?.id == demo.days[2].id)
  }
}

@MainActor private final class RefreshingLogs: StudentTrainingLogRepository {
  var onNextRead: (() async -> Void)?
  private let base = InMemoryStudentTrainingLogRepository()
  func recordSet(_ log: StudentSetLog) async throws -> StudentSetLog {
    try await base.recordSet(log)
  }
  func fetchLogs(studentID: UUID, in dateRange: ClosedRange<Date>) async throws -> [StudentSetLog] {
    let records = try await base.fetchLogs(studentID: studentID, in: dateRange)
    let action = onNextRead
    onNextRead = nil
    await action?()
    return records
  }
  func fetchLogsForExercise(studentID: UUID, planExerciseID: UUID) async throws -> [StudentSetLog] {
    try await base.fetchLogsForExercise(studentID: studentID, planExerciseID: planExerciseID)
  }
}

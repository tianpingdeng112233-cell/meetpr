import CoreModels
import DesignSystem
import Foundation
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@Suite @MainActor struct SetSyncControlTests {
  enum Delivery { case rejected, offline, leftPage, changedDay }

  @Test(arguments: [Delivery.rejected, .offline, .leftPage, .changedDay])
  func finishLaterShowsSuccessOnlyAfterDeliveryOnTheSameVisit(delivery: Delivery) async throws {
    let student = StudentDemoSeed.studentID
    let plan = StudentAddedTestPlan.unsettledDemo()
    let old = Date.now.addingTimeInterval(-864_000)
    let day = plan.days[0].replacingCompletion(completedAt: old, source: "manual")
    let finished = StudentPlanView(
      cycleID: plan.cycleID, weekIndex: 1, startDate: old, days: [day, plan.days[1]])
    let repo = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: finished]))
    let rows = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
    let logs = InMemoryStudentTrainingLogRepository(
      seed: rows.dropFirst().map {
        TodayWorkoutViewModel.makeLog(
          from: $0, studentID: student, completed: true, failed: false, loggedAt: day.date)
      })
    var attempts = 0
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) { record in
      attempts += 1
      if attempts == 1 {
        if delivery == .rejected { throw SetSyncFailure.rejected }
        throw URLError(.notConnectedToInternet)
      }
      return .planned(try await logs.recordSet(record.plannedLog))
    }
    let model = TodayWorkoutViewModel(plans: repo, logs: logs, setSyncQueue: queue)
    await model.load(dayID: day.id, studentID: student)
    model.enterTrainingPage()
    let view = TodayWorkoutView(
      studentID: student, date: day.date, plans: repo, logs: logs, preloadedViewModel: model)
    #expect(await model.commitSet(rowIndex: 0))
    await queue.drain()
    #expect(queue.pendingCount(dayID: day.id) == 1)
    #expect(try view.inspect().findAll(PlanNoticeToast.self).isEmpty)
    if delivery == .rejected {
      let dock = try view.inspect().find(TrainingCompletionDock.self)
      _ = try dock.find(DayCompletionBanner.self)
      try dock.find(button: StudentStrings.localized(.setSyncRetry)).tap()
      #expect(!queue.hasRejected(dayID: day.id))
    } else if delivery == .leftPage {
      model.leaveTrainingPage()
      model.enterTrainingPage()
    } else if delivery == .changedDay {
      await model.load(dayID: plan.days[1].id, studentID: student)
      await model.load(dayID: day.id, studentID: student)
    }
    await queue.drain()
    #expect(attempts == 2)
    #expect(queue.pendingCount(dayID: day.id) == 0)
    let toasts = try view.inspect().findAll(PlanNoticeToast.self).map { try $0.actualView().text }
    let stayed = delivery == .rejected || delivery == .offline
    #expect(toasts == (stayed ? [StudentStrings.localized(.openSetsDone)] : []))
    #expect(model.completionPhase == nil)
  }

  @Test func failedControlUsesOrange() async throws {
    let queue = try SetSyncQueue(studentID: UUID(), storage: MemorySetSyncStorage()) { _ in
      throw SetSyncFailure.rejected
    }
    let day = UUID()
    try queue.enqueue(dayID: day, trainingDate: Date(), draft: SetSyncQueueTests.draft())
    await queue.drain()
    let coordinator = SetSyncCompletionCoordinator(queue: queue)
    #expect(!(await coordinator.prepare(dayID: day)))
    let view = SetSyncCompletionControl(coordinator: coordinator, onComplete: {})
    let inspected = try view.inspect()
    #expect(
      try inspected.find(ViewType.HStack.self).foregroundStyleShapeStyle(Color.self)
        == Color.MeetPR.failure)
    #expect(
      try inspected.find(text: StudentStrings.localized(.setSyncFailedBody)).string().isEmpty
        == false)
  }

  @Test func syncingUsesFinishButtonForeground() async throws {
    let queue = try SetSyncQueue(studentID: UUID(), storage: MemorySetSyncStorage()) {
      .planned($0.plannedLog)
    }
    let day = UUID()
    try queue.enqueue(dayID: day, trainingDate: Date(), draft: SetSyncQueueTests.draft())
    let clock = SetSyncTestClock()
    let coordinator = SetSyncCompletionCoordinator(queue: queue, sleep: { await clock.sleep() })
    let waiting = Task { await coordinator.prepare(dayID: day) }
    await clock.waitUntilSleeping()
    let view = SetSyncCompletionControl(coordinator: coordinator, onComplete: {})
    let stack = try view.inspect().find(ViewType.HStack.self)
    #expect(try stack.foregroundStyleShapeStyle(Color.self) == Color.MeetPR.finishText)
    #expect(try stack.find(ViewType.ProgressView.self).tint() == Color.MeetPR.finishText)
    coordinator.reset()
    clock.advance()
    _ = await waiting.value
  }
}

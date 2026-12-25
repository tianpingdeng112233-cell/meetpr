import CoreModels
import Foundation
import RepositoryContracts
import Testing

@testable import StudentKit

@MainActor
@Test(arguments: [false, true], [false, true])
func finishLaterRecoveryRequiresAPrescribedResult(videoWait: Bool, failed: Bool) async throws {
  let student = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let day = plan.days[0]
  let plans = SlowCompletionMutationRepository(plan: plan)
  await plans.releaseComplete()
  let row = try #require(TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []).first)
  let logs = InMemoryStudentTrainingLogRepository(seed: [
    TodayWorkoutViewModel.makeLog(
      from: row, studentID: student, completed: false, failed: failed, loggedAt: day.date)
  ])
  let storage = MemorySetSyncStorage()
  let gate = try WorkoutCompletionGate(studentID: student, storage: storage)
  try gate.request(dayID: day.id, finishLater: true)
  if videoWait {
    try gate.waitForVideos(
      dayID: day.id, trainingDate: day.date, startedAt: .now,
      scope: WorkoutVideoScope(drafts: [row]))
  }
  let queue = try SetSyncQueue(studentID: student, storage: storage) { .planned($0.plannedLog) }
  let harness = VideoUploadHarness()
  let session = StudentSetSyncSession(
    queue: queue, plans: plans, videos: harness.manager, onLogout: {})
  queue.videoCompletion?.recoveryLogs = logs
  session.start()
  defer { session.stop() }
  try await waitForSetSync { queue.completionGate.pendingDays.isEmpty }
  #expect(await plans.completeCallCount == (failed ? 1 : 0))
  let result = try await plans.fetchDay(studentID: student, dayID: day.id)
  #expect((result?.completedAt != nil) == failed)
  let restarted = try WorkoutCompletionGate(studentID: student, storage: storage)
  #expect(restarted.pendingDays.isEmpty)
}

@MainActor
@Test(arguments: [false, true])
func finishLaterClearingLastResultDiscardsFailedRequestImmediately(queued: Bool) async throws {
  let student = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let day = plan.days[0]
  let plans = SlowCompletionMutationRepository(plan: plan)
  await plans.releaseComplete(failing: true)
  let logs = InMemoryStudentTrainingLogRepository()
  let storage = MemorySetSyncStorage()
  let queue = try SetSyncQueue(studentID: student, storage: storage) {
    .planned(try await logs.recordSet($0.plannedLog))
  }
  let model = TodayWorkoutViewModel(plans: plans, logs: logs, setSyncQueue: queued ? queue : nil)
  await model.load(dayID: day.id, studentID: student)
  let row = try #require(model.currentDrafts?.first)
  #expect(await model.commitSet(rowIndex: 0))
  await queue.drain()
  await model.requestFinish()
  await model.confirmFinish(skipReminder: false, later: true)
  #expect(await plans.completeCallCount == 1)
  #expect(model.currentDay?.completedAt == nil)
  await model.cycleSetResult(id: row.id)
  #expect(model.currentDrafts?.first?.failed == true)
  #expect(queue.completionGate.finishesLater(dayID: day.id) == queued)
  await model.cycleSetResult(id: row.id)
  #expect(TrainingSetProgress(model.currentDrafts ?? []).done == 0)
  let restored = try WorkoutCompletionGate(studentID: student, storage: storage)
  #expect(restored.pendingDays.isEmpty)
  #expect(await model.commitSet(rowIndex: 0))
  await queue.drain()
  await model.requestFinish()
  #expect(model.finishConfirmation?.done == 1)
  #expect(await plans.completeCallCount == 1)
}

@MainActor
@Test func completionPresentsCelebrationWhileSendingThenConfirmsReceipt() async throws {
  let plan = StudentDemoSeed.makePlanView()
  let cursorID = try #require(StudentPlanSequence.cursorDay(in: plan)?.id)
  let plans = SlowCompletionMutationRepository(plan: plan)
  let viewModel = TodayWorkoutViewModel(
    plans: plans, logs: InMemoryStudentTrainingLogRepository()
  )
  await viewModel.load(dayID: cursorID, studentID: StudentDemoSeed.studentID)

  let completion = Task { await viewModel.completeCurrentDay() }
  await plans.waitUntilCompleteStarted()
  #expect(viewModel.completionPhase == .celebration)
  #expect(viewModel.isCompletionSending)
  #expect(
    try receiptText(viewModel)
      == studentCopy("正在发送给教练…", traditional: "正在傳送給教練…", english: "Sending to your coach…"))

  await plans.releaseComplete()
  #expect(await completion.value)
  #expect(viewModel.completionPhase == .celebration)
  #expect(!viewModel.isCompletionSending)
  #expect(
    try receiptText(viewModel)
      == studentCopy(
        "教练已收到你的训练日志", traditional: "教練已收到你的訓練日誌", english: "Your coach received your training log")
  )
  #expect(viewModel.completionRevision == 1)
}

@MainActor
private func receiptText(_ viewModel: TodayWorkoutViewModel) throws -> String {
  guard case .loaded(let day, let drafts) = viewModel.state else {
    throw CompletionTestError.unexpectedState
  }
  return WorkoutCompletionPresentation(
    day: day, drafts: drafts, references: [:], weekCode: "W1D1", coachName: nil,
    isSendingToCoach: viewModel.isCompletionSending
  ).coachReceiptText
}

private enum CompletionTestError: Error {
  case unexpectedState
  case serviceUnavailable
}

@MainActor
@Test(arguments: [false, true])
func completionDoesNotReopenDismissedReward(failing: Bool) async throws {
  let plan = StudentDemoSeed.makePlanView()
  let cursorID = try #require(StudentPlanSequence.cursorDay(in: plan)?.id)
  let plans = SlowCompletionMutationRepository(plan: plan)
  let viewModel = TodayWorkoutViewModel(
    plans: plans, logs: InMemoryStudentTrainingLogRepository()
  )
  await viewModel.load(dayID: cursorID, studentID: StudentDemoSeed.studentID)
  let completion = Task { await viewModel.completeCurrentDay() }
  await plans.waitUntilCompleteStarted()
  viewModel.completionPhase = nil
  await plans.releaseComplete(failing: failing)
  #expect(await completion.value == !failing)
  #expect(viewModel.completionPhase == nil)
  #expect(!viewModel.isCompletionSending)
  #expect((viewModel.actionErrorMessage != nil) == failing)
}

@MainActor
@Test func completionSendingReceiptUsesTheInterfaceLanguage() throws {
  let day = try #require(StudentPlanSequence.cursorDay(in: StudentDemoSeed.makePlanView()))
  let presentation = WorkoutCompletionPresentation(
    day: day, drafts: [], references: [:], weekCode: "W1D1", coachName: "Coach",
    isSendingToCoach: true, locale: studentTestLocale)
  #expect(
    presentation.coachReceiptText
      == studentCopy("正在发送给教练…", traditional: "正在傳送給教練…", english: "Sending to your coach…"))
}

@MainActor
@Test func completionFailureClosesCelebrationPreservesSetsAndAllowsRetry() async throws {
  let plan = StudentAddedTestPlan.unsettledDemo()
  let cursorID = try #require(StudentPlanSequence.cursorDay(in: plan)?.id)
  let plans = SlowCompletionMutationRepository(plan: plan)
  let viewModel = TodayWorkoutViewModel(
    plans: plans, logs: InMemoryStudentTrainingLogRepository()
  )
  await viewModel.load(dayID: cursorID, studentID: StudentDemoSeed.studentID)
  await viewModel.toggleComplete(rowIndex: 0)
  let original = viewModel.state

  let completion = Task { await viewModel.completeCurrentDay() }
  await plans.waitUntilCompleteStarted()
  #expect(viewModel.completionPhase == .celebration)
  guard case .loaded(let pendingDay, _) = viewModel.state else {
    throw CompletionTestError.unexpectedState
  }
  #expect(pendingDay.completedAt != nil)
  await plans.releaseComplete(failing: true)
  #expect(!(await completion.value))
  #expect(viewModel.completionPhase == nil)
  #expect(!viewModel.isCompletionSending)
  if case .loaded(let originalDay, let originalDrafts) = original {
    #expect(viewModel.currentDay?.completedAt == originalDay.completedAt)
    #expect(viewModel.currentDrafts?.first?.actualWeight == originalDrafts.first?.actualWeight)
    #expect(viewModel.currentDrafts?.first?.actualReps == originalDrafts.first?.actualReps)
    #expect(viewModel.currentDrafts?.map(\.completed) == originalDrafts.map(\.completed))
  }
  #expect(viewModel.actionErrorMessage == StudentStrings.localized(.todayWorkoutViewModel001))
  #expect(viewModel.completionRevision == 0)

  await plans.releaseComplete()
  #expect(await viewModel.completeCurrentDay())
  #expect(viewModel.actionErrorMessage == nil)
}

@MainActor
@Test func completionMutationsIgnoreDuplicateCallsWhileRequestIsInFlight() async throws {
  let studentID = StudentDemoSeed.studentID
  let plan = StudentDemoSeed.makePlanView()
  let cursorID = try #require(StudentPlanSequence.cursorDay(in: plan)?.id)
  let plans = SlowCompletionMutationRepository(plan: plan)
  let viewModel = TodayWorkoutViewModel(
    plans: plans,
    logs: InMemoryStudentTrainingLogRepository()
  )
  await viewModel.load(dayID: cursorID, studentID: studentID)

  let firstComplete = Task { await viewModel.completeCurrentDay() }
  await plans.waitUntilCompleteStarted()
  let duplicateComplete = Task { await viewModel.completeCurrentDay() }
  await Task.yield()

  #expect(await plans.completeCallCount == 1)
  await plans.releaseComplete()
  #expect(await firstComplete.value)
  #expect(!(await duplicateComplete.value))

  let firstUndo = Task { await viewModel.undoCurrentDayCompletion() }
  await plans.waitUntilUndoStarted()
  let duplicateUndo = Task { await viewModel.undoCurrentDayCompletion() }
  await Task.yield()

  #expect(await plans.undoCallCount == 1)
  await plans.releaseUndo()
  #expect(await firstUndo.value)
  #expect(!(await duplicateUndo.value))
}

@MainActor
@Test func completionTimeoutRollsBackWithoutWaitingForUncooperativeRequest() async throws {
  let plan = StudentAddedTestPlan.unsettledDemo()
  let cursorID = try #require(StudentPlanSequence.cursorDay(in: plan)?.id)
  let plans = SlowCompletionMutationRepository(plan: plan)
  let clock = CompletionTestClock()
  let viewModel = TodayWorkoutViewModel(
    plans: plans, logs: InMemoryStudentTrainingLogRepository(),
    completionSleep: { await clock.sleep() }
  )
  await viewModel.load(dayID: cursorID, studentID: StudentDemoSeed.studentID)
  await viewModel.toggleComplete(rowIndex: 0)
  let original = viewModel.state
  let completion = Task { await viewModel.completeCurrentDay() }
  await plans.waitUntilCompleteStarted()
  await clock.waitUntilSleeping()
  #expect(viewModel.completionPhase == .celebration)
  await clock.fire()

  // This must return before the repository cooperates with cancellation.
  #expect(!(await completion.value))
  #expect(viewModel.completionPhase == nil)
  #expect(!viewModel.isCompletionSending)
  if case .loaded(let originalDay, let originalDrafts) = original {
    #expect(viewModel.currentDay?.completedAt == originalDay.completedAt)
    #expect(viewModel.currentDrafts?.first?.actualWeight == originalDrafts.first?.actualWeight)
    #expect(viewModel.currentDrafts?.first?.actualReps == originalDrafts.first?.actualReps)
    #expect(viewModel.currentDrafts?.map(\.completed) == originalDrafts.map(\.completed))
  }
  #expect(viewModel.actionErrorMessage == StudentStrings.localized(.todayWorkoutViewModel001))
  await plans.releaseComplete()
  await Task.yield()
  #expect(viewModel.completionPhase == nil)
  if case .loaded(let originalDay, let originalDrafts) = original {
    #expect(viewModel.currentDay?.completedAt == originalDay.completedAt)
    #expect(viewModel.currentDrafts?.first?.actualWeight == originalDrafts.first?.actualWeight)
    #expect(viewModel.currentDrafts?.first?.actualReps == originalDrafts.first?.actualReps)
    #expect(viewModel.currentDrafts?.map(\.completed) == originalDrafts.map(\.completed))
  }
  #expect(viewModel.completionRevision == 0)
}

private actor CompletionTestClock {
  private var sleeper: CheckedContinuation<Void, Never>?
  private var startWaiters: [CheckedContinuation<Void, Never>] = []

  func sleep() async {
    await withCheckedContinuation { continuation in
      sleeper = continuation
      for waiter in startWaiters { waiter.resume() }
      startWaiters = []
    }
  }

  func waitUntilSleeping() async {
    guard sleeper == nil else { return }
    await withCheckedContinuation { startWaiters.append($0) }
  }

  func fire() {
    sleeper?.resume()
    sleeper = nil
  }
}

private actor SlowCompletionMutationRepository: StudentPlanRepository {
  private var plan: StudentPlanView
  private var canComplete = false
  private var canUndo = false
  private var failsCompletion = false
  private var completeGateWaiters: [CheckedContinuation<Void, Never>] = []
  private var undoGateWaiters: [CheckedContinuation<Void, Never>] = []
  private var completeStartWaiters: [CheckedContinuation<Void, Never>] = []
  private var undoStartWaiters: [CheckedContinuation<Void, Never>] = []
  private(set) var completeCallCount = 0
  private(set) var undoCallCount = 0

  init(plan: StudentPlanView) {
    self.plan = plan
  }

  func fetchCurrentPlan(studentID: UUID) async throws -> StudentPlanView? {
    plan
  }

  func refreshCurrentPlan(studentID: UUID) async throws -> StudentPlanView? {
    plan
  }

  func fetchCycleDays(studentID: UUID) async throws -> [StudentPlanDay] {
    plan.days
  }

  func completeDay(id: UUID, studentID: UUID) async throws -> PlanDayCompletion {
    completeCallCount += 1
    resume(&completeStartWaiters)
    if !canComplete {
      await withCheckedContinuation { completeGateWaiters.append($0) }
    }
    if failsCompletion { throw CompletionTestError.serviceUnavailable }
    let completedAt = Date(timeIntervalSince1970: 2_000_000_000)
    replaceDay(id: id, completedAt: completedAt, source: "manual")
    return PlanDayCompletion(
      id: UUID(),
      dayID: id,
      studentID: studentID,
      source: "manual",
      completedAt: completedAt
    )
  }

  func undoDayCompletion(id: UUID, studentID: UUID) async throws {
    undoCallCount += 1
    resume(&undoStartWaiters)
    if !canUndo {
      await withCheckedContinuation { undoGateWaiters.append($0) }
    }
    replaceDay(id: id, completedAt: nil, source: nil)
  }

  func waitUntilCompleteStarted() async {
    guard completeCallCount == 0 else { return }
    await withCheckedContinuation { completeStartWaiters.append($0) }
  }

  func waitUntilUndoStarted() async {
    guard undoCallCount == 0 else { return }
    await withCheckedContinuation { undoStartWaiters.append($0) }
  }

  func releaseComplete(failing: Bool = false) {
    failsCompletion = failing
    canComplete = true
    resume(&completeGateWaiters)
  }

  func releaseUndo() {
    canUndo = true
    resume(&undoGateWaiters)
  }

  private func replaceDay(id: UUID, completedAt: Date?, source: String?) {
    plan = StudentPlanView(
      cycleID: plan.cycleID,
      weekIndex: plan.weekIndex,
      startDate: plan.startDate,
      endDate: plan.endDate,
      planKind: plan.planKind,
      publishedAt: plan.publishedAt,
      totalShiftDays: plan.totalShiftDays,
      latestShiftCreatedAt: plan.latestShiftCreatedAt,
      days: plan.days.map { day in
        day.id == id
          ? day.replacingCompletion(completedAt: completedAt, source: source)
          : day
      }
    )
  }

  private func resume(_ waiters: inout [CheckedContinuation<Void, Never>]) {
    for waiter in waiters {
      waiter.resume()
    }
    waiters = []
  }
}

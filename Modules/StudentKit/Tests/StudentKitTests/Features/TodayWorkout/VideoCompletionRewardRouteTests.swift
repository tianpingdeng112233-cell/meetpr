import CoreModels
import Foundation
import RepositoryContracts
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@Suite @MainActor struct VideoCompletionRewardRouteTests {
  @Test func deferredRewardCannotPresentOrMarkAnotherDay() async throws {
    let student = UUID()
    let plan = StudentAddedTestPlan.unsettledDemo()
    let first = plan.days[0]
    let next = plan.days[1]
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let view = TodayWorkoutView(
      studentID: student, plans: plans, logs: InMemoryStudentTrainingLogRepository(),
      planHandoff: TodayWorkoutPlanHandoff(plan: plan, dayID: first.id, existingLogs: []))
    let state = try #require(
      Mirror(reflecting: view).descendant("_viewModel") as? State<TodayWorkoutViewModel>)
    let model = state.wrappedValue
    await model.load(dayID: first.id, studentID: student)
    model.completionPhase = .celebration
    await model.load(dayID: first.id, studentID: student)
    #expect(model.completionPhase == .celebration)
    // Asking for another day is not enough: that load can fail and leave this day on screen.
    model.prepareForWorkoutSelection(dayID: next.id, studentID: student)
    #expect(model.completionPhase == .celebration)
    #expect(model.completionDayID == first.id)
    await model.load(dayID: next.id, studentID: student)
    try #require(model.currentDay?.id == next.id)
    #expect(model.completionPhase == nil)
    let flows = try view.completionFlow(phase: .celebration).inspect()
      .findAll(WorkoutCompletionFlowView.self)
    #expect(flows.isEmpty)
    try flows.first?.actualView().onFinish()
    #expect(
      !UserDefaultsSessionReviewStore().didCompleteReview(
        studentId: student, date: next.scheduledDate))
  }

  @Test func aRefreshThatMovesToAnotherDayDropsTheOldReward() async throws {
    let student = UUID()
    let plan = StudentAddedTestPlan.unsettledDemo()
    let first = plan.days[0]
    let next = plan.days[1]
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: first.id, studentID: student)
    model.completionPhase = .celebration
    // Hidden by the day check, a leftover celebration would still swallow every touch.
    await model.refreshCurrentPlan(dayID: next.id, studentID: student)
    try #require(model.currentDay?.id == next.id)
    #expect(model.completionPhase == nil)
  }

  @Test func reviewOpenedBeforeTheDayLoadsStaysWithThatDay() async throws {
    let student = UUID()
    let plan = StudentAddedTestPlan.unsettledDemo()
    let day = plan.days[0]
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: InMemoryStudentTrainingLogRepository())
    model.showReview(of: day.id)
    #expect(model.completionDayID == day.id)
    await model.load(dayID: day.id, studentID: student)
    #expect(model.completionPhase == .review)
    #expect(model.completionDayID == day.id)
  }

  @Test(arguments: [true, false])
  func actualRewardCloseCallbackKeepsWaitingDayAndPreservesOrdinaryNavigation(waiting: Bool)
    async throws
  {
    let student = UUID()
    let plan = StudentAddedTestPlan.unsettledDemo()
    let day = try #require(plan.days.dropFirst().first)
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) {
      .planned($0.plannedLog)
    }
    if waiting {
      try queue.completionGate.request(dayID: day.id)
      try queue.completionGate.waitForVideos(
        dayID: day.id, trainingDate: day.scheduledDate, startedAt: Date())
    }
    var todayNavigations = 0
    let harness = VideoUploadHarness()
    let view = TodayWorkoutView(
      studentID: student, setSyncQueue: queue, plans: plans,
      logs: InMemoryStudentTrainingLogRepository(),
      videoUploads: VideoUploadServices(manager: harness.manager),
      planHandoff: TodayWorkoutPlanHandoff(plan: plan, dayID: day.id, existingLogs: []),
      onOpenCoach: { todayNavigations += 1 })
    let state = try #require(
      Mirror(reflecting: view).descendant("_viewModel") as? State<TodayWorkoutViewModel>)
    let model = state.wrappedValue
    await model.load(dayID: day.id, studentID: student)
    model.completionPhase = .celebration
    // Invoke the actual callback handed to the reward sheet, not a duplicate route predicate.
    let flow = try view.completionFlow(phase: .celebration).inspect()
      .find(WorkoutCompletionFlowView.self).actualView()
    flow.onFinish()
    #expect(todayNavigations == 0)
    #expect(model.completionPhase == nil)
    #expect(
      UserDefaultsSessionReviewStore().didCompleteReview(
        studentId: student, date: day.scheduledDate))
    if waiting {
      #expect(queue.completionGate.pendingDays == [day.id])
      guard case .loaded(let visibleDay, _) = model.state else {
        Issue.record("Waiting day must stay loaded after closing the reward")
        return
      }
      #expect(visibleDay.id == day.id)
    }
  }
}

extension VideoCompletionRewardRouteTests {
  @Test(arguments: [false, true])
  func finishLaterEmptyWaitingDayDropsTheLocalCompletion(clearLocally: Bool) async throws {
    let student = StudentDemoSeed.studentID
    let plan = StudentAddedTestPlan.unsettledDemo()
    let day = plan.days[0]
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let row = try #require(TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []).first)
    let log = TodayWorkoutViewModel.makeLog(
      from: row, studentID: student, completed: clearLocally, failed: false, loggedAt: day.date)
    let logs = InMemoryStudentTrainingLogRepository(seed: [log])
    let storage = MemorySetSyncStorage()
    let gate = try WorkoutCompletionGate(studentID: student, storage: storage)
    try gate.request(dayID: day.id, finishLater: true)
    try gate.waitForVideos(
      dayID: day.id, trainingDate: day.date, startedAt: .now,
      scope: WorkoutVideoScope(drafts: [row]))
    let queue = try SetSyncQueue(studentID: student, storage: storage) {
      .planned(try await logs.recordSet($0.plannedLog))
    }
    let harness = VideoUploadHarness()
    let session = StudentSetSyncSession(
      queue: queue, plans: plans, videos: harness.manager, onLogout: {})
    defer { session.stop() }
    let model = TodayWorkoutViewModel(plans: plans, logs: logs, setSyncQueue: queue)
    await model.load(dayID: day.id, studentID: student)
    #expect(model.currentDay?.completedAt != nil)
    if clearLocally {
      await model.cycleSetResult(id: row.id)
      await model.cycleSetResult(id: row.id)
      #expect(TrainingSetProgress(model.currentDrafts ?? []).done == 0)
    } else {
      await queue.videoCompletion?.refresh()
      await model.receiveVideoCompletion()
    }
    let restarted = try WorkoutCompletionGate(studentID: student, storage: storage)
    #expect(restarted.pendingDays.isEmpty)
    #expect(model.currentDay?.completedAt == nil)
    #expect(model.displayedPlan?.days.first?.completedAt == nil)
    #expect(model.planDays.first?.completedAt == nil)
    #expect(await model.commitSet(rowIndex: 0))
    await queue.drain()
    await queue.videoCompletion?.refresh()
    #expect(try await plans.fetchDay(studentID: student, dayID: day.id)?.completedAt == nil)
  }

  @Test func finishLaterSwitchWhileCheckingVideosStillMarksTheOriginalDay() async throws {
    let student = UUID()
    let plan = StudentAddedTestPlan.unsettledDemo()
    let day = plan.days[0]
    let next = plan.days[1]
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let logs = InMemoryStudentTrainingLogRepository()
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) {
      .planned(try await logs.recordSet($0.plannedLog))
    }
    let repository = DeferredVideoCheck()
    let manager = VideoUploadManager(
      service: MockVideoUploadService(), exporter: MockVideoExporter(), repository: repository,
      filesDirectory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    queue.videoCompletion = VideoCompletionCoordinator(queue: queue, plans: plans, videos: manager)
    defer { queue.videoCompletion?.stop() }
    let model = TodayWorkoutViewModel(plans: plans, logs: logs, setSyncQueue: queue)
    await model.load(dayID: day.id, studentID: student)
    #expect(await model.commitSet(rowIndex: 0))
    await queue.drain()
    let setID = try #require(model.currentDrafts?.first?.loggedSetID)
    let remaining = TrainingSetProgress(model.currentDrafts ?? []).remaining
    await model.requestFinish()
    let completion = Task { await model.confirmFinish(skipReminder: false, later: true) }
    try await waitUntilOnMain { await repository.waiting }
    await model.load(dayID: next.id, studentID: student)
    await repository.resume(
      VideoAttachment(
        id: UUID(), setLogID: setID, studentID: student, status: .pending,
        contentType: "video/mp4", durationSeconds: 1, sizeBytes: 1,
        recordedAt: .now, trainingDate: day.scheduledDate))
    await completion.value
    let original = try #require(model.displayedPlan?.days.first { $0.id == day.id })
    #expect(original.completionSource == "manual")
    #expect(model.openSetCount(for: original) == remaining)
    #expect(model.currentDay?.id == next.id)
    #expect(model.completionPhase == nil)
  }

  @Test func delayedVideoCheckDoesNotSwapTheNewDayBackForItsReward() async throws {
    let student = UUID()
    let plan = StudentAddedTestPlan.unsettledDemo()
    let day = plan.days[0]
    let next = plan.days[1]
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) {
      .planned($0.plannedLog)
    }
    let repository = DeferredVideoCheck()
    let manager = VideoUploadManager(
      service: MockVideoUploadService(), exporter: MockVideoExporter(), repository: repository,
      filesDirectory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    queue.videoCompletion = VideoCompletionCoordinator(queue: queue, plans: plans, videos: manager)
    defer { queue.videoCompletion?.stop() }
    let workout = TodayWorkoutViewModel(
      plans: plans, logs: InMemoryStudentTrainingLogRepository(), setSyncQueue: queue)
    await workout.load(dayID: day.id, studentID: student)
    let completion = Task { await workout.completeCurrentDay() }
    try await waitUntilOnMain { await repository.waiting }
    await workout.load(dayID: next.id, studentID: student)
    try #require(workout.currentDay?.id == next.id)
    await repository.resume(
      VideoAttachment(
        id: UUID(), setLogID: UUID(), studentID: student, status: .pending,
        contentType: "video/mp4", durationSeconds: 1, sizeBytes: 1,
        recordedAt: .now, trainingDate: day.scheduledDate))
    #expect(await completion.value)
    #expect(queue.completionGate.pendingDays.contains(day.id))
    #expect(workout.currentDay?.id == next.id)
    #expect(workout.completionPhase == nil)
  }
}

private actor DeferredVideoCheck: VideoAttachmentRepository {
  private var record: VideoAttachment?
  private var pending: CheckedContinuation<[VideoAttachment], Never>?
  var waiting: Bool { pending != nil }

  func resume(_ video: VideoAttachment) {
    record = video
    pending?.resume(returning: [video])
    pending = nil
  }

  func fetchAll(studentID: UUID) async -> [VideoAttachment] {
    if let record { return [record] }
    return await withCheckedContinuation { pending = $0 }
  }
  func save(_ attachment: VideoAttachment) {}
  func persistUploadedPart(_ part: VideoUploadedPart, recordID: UUID, expectedUploadGeneration: Int)
    -> VideoAttachment?
  { nil }
  func fetch(id: UUID) -> VideoAttachment? { nil }
  func fetch(setLogID: UUID) -> [VideoAttachment] { [] }
  func delete(id: UUID) {}
  func playbackURL(for attachment: VideoAttachment) -> URL? { nil }
}

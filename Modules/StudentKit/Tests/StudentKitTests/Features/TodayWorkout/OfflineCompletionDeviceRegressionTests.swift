import CoreModels
import Foundation
import RepositoryContracts
import Testing

@testable import StudentKit

/// 2026-11-05 iPhone 12 walkthrough regressions (spec 101 B).
@Suite @MainActor struct OfflineCompletionDeviceRegressionTests {
  /// Airplane mode, every video already delivered: the completion request
  /// fails offline. The reward must stay and completion must go out once the
  /// network returns, instead of the reward being dismissed.
  @Test func offlineCompletionKeepsRewardAndCompletesWhenOnline() async throws {
    let student = StudentDemoSeed.studentID
    let plan = StudentAddedTestPlan.unsettledDemo()
    let day = plan.days[0]
    let plans = OfflineTogglePlanRepository(
      base: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])))
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) {
      .planned($0.plannedLog)
    }
    let harness = VideoUploadHarness()
    let session = StudentSetSyncSession(
      queue: queue, plans: plans, videos: harness.manager, onLogout: {})
    let workout = TodayWorkoutViewModel(
      plans: plans, logs: InMemoryStudentTrainingLogRepository(), setSyncQueue: queue)
    await workout.load(dayID: day.id, studentID: student)

    plans.offline = true
    queue.start()
    #expect(await workout.completeCurrentDay())
    #expect(workout.completionPhase == .celebration)
    #expect(workout.actionErrorMessage == nil)
    #expect(queue.completionGate.videoWait(dayID: day.id) != nil)
    #expect(try await plans.base.fetchDay(studentID: student, dayID: day.id)?.completedAt == nil)

    plans.offline = false
    await queue.videoCompletion?.refresh()
    #expect(try await plans.base.fetchDay(studentID: student, dayID: day.id)?.completedAt != nil)
    #expect(queue.completionGate.pendingDays.isEmpty)
    session.stop()
  }

  @Test(arguments: [false, true])
  func offlineLastSetOrHoldRestoresTheExactCompletionIntent(hold: Bool) async throws {
    let student = StudentDemoSeed.studentID
    let plan = StudentAddedTestPlan.unsettledDemo()
    let day = plan.days[0]
    let storage = MemorySetSyncStorage()
    let logs = InMemoryStudentTrainingLogRepository()
    var online = false
    let queue = try SetSyncQueue(studentID: student, storage: storage) { record in
      guard online else { throw URLError(.notConnectedToInternet) }
      return .planned(try await logs.recordSet(record.plannedLog))
    }
    let plans = OfflineTogglePlanRepository(
      base: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])))
    let harness = VideoUploadHarness()
    let session = StudentSetSyncSession(
      queue: queue, plans: plans, videos: harness.manager, onLogout: {})
    defer { session.stop() }
    let model = TodayWorkoutViewModel(plans: plans, logs: logs, setSyncQueue: queue)
    await model.load(dayID: day.id, studentID: student)
    let rows = try #require(model.currentDrafts)
    #expect(rows.count >= 2)
    #expect(await model.commitSet(rowIndex: 0))
    await queue.drain()
    if hold {
      model.updateWeight(rowIndex: 1, weight: 130)
      #expect(await model.completeCurrentDay())
    } else {
      for index in rows.indices.dropFirst() { #expect(await model.commitSet(rowIndex: index)) }
    }
    #expect(model.completionPhase == .celebration)
    #expect(model.currentDay?.completedAt != nil)
    #expect(model.currentDrafts?.allSatisfy { $0.completed } == true)
    let restored = try WorkoutCompletionGate(studentID: student, storage: storage)
    #expect(restored.pendingDays == [day.id])
    if hold {
      #expect(
        restored.fill(dayID: day.id)?.contains {
          $0.weightKg == "130" && $0.setIndex == rows[1].prescribed.setIndex
        } == true)
    } else {
      #expect(restored.fill(dayID: day.id) == nil)
    }
    #expect(try await plans.base.fetchDay(studentID: student, dayID: day.id)?.completedAt == nil)
    online = true
    await queue.drain()
    await queue.videoCompletion?.refresh()
    #expect(queue.completionGate.pendingDays.isEmpty)
    #expect(try await plans.base.fetchDay(studentID: student, dayID: day.id)?.completedAt != nil)
  }

  /// Offline camera handoff: no set ID yet is the normal pending path, not a
  /// processing failure, and a failure for one set never shows on another.
  @Test func pendingVideoIsNotAProcessingFailureAndFailuresStayOnTheirSet() async throws {
    let harness = VideoUploadHarness()
    let model = VideoAttachmentViewModel(manager: harness.manager)
    let source = FileManager.default.temporaryDirectory
      .appending(path: "offline-\(UUID().uuidString).mov")
    try Data([0, 1, 2]).write(to: source)
    let draftID = UUID()
    await model.attach(
      sourceURL: source, draftID: draftID, studentID: StudentDemoSeed.studentID,
      trainingDate: Date(), resolveSetLogID: { nil })
    #expect(model.lastErrorMessage == nil)

    let failedDraft = UUID()
    model.reportVideoProcessingFailure(draftID: failedDraft)
    #expect(model.processingFailureMessage(forDraftID: failedDraft) != nil)
    #expect(model.processingFailureMessage(forDraftID: draftID) == nil)
    model.reportVideoProcessingFailure()
    #expect(model.processingFailureMessage(forDraftID: draftID) != nil)
  }
}

/// Wraps the in-memory repository; while `offline`, completion fails like a
/// dropped connection.
private final class OfflineTogglePlanRepository: StudentPlanRepository, @unchecked Sendable {
  let base: InMemoryStudentPlanRepository
  var offline = false
  @MainActor private(set) var sentFills: [[DayCompletionFill]?] = []

  func completeDay(
    id: UUID, studentID: UUID, actualCompletionDate: String?, fill: [DayCompletionFill]?
  ) async throws -> PlanDayCompletion {
    await MainActor.run { sentFills.append(fill) }
    return try await completeDay(id: id, studentID: studentID)
  }

  init(base: InMemoryStudentPlanRepository) { self.base = base }

  func fetchPlan(id: UUID, studentID: UUID) async throws -> StudentPlanView? {
    try await base.fetchPlan(id: id, studentID: studentID)
  }
  func fetchCurrentPlan(studentID: UUID) async throws -> StudentPlanView? {
    try await base.fetchCurrentPlan(studentID: studentID)
  }
  func refreshCurrentPlan(studentID: UUID) async throws -> StudentPlanView? {
    try await base.refreshCurrentPlan(studentID: studentID)
  }
  func fetchDay(studentID: UUID, dayID: UUID) async throws -> StudentPlanDay? {
    if offline { throw URLError(.notConnectedToInternet) }
    return try await base.fetchDay(studentID: studentID, dayID: dayID)
  }
  func fetchCycleDays(studentID: UUID) async throws -> [StudentPlanDay] {
    try await base.fetchCycleDays(studentID: studentID)
  }
  func completeDay(id: UUID, studentID: UUID) async throws -> PlanDayCompletion {
    if offline { throw URLError(.notConnectedToInternet) }
    return try await base.completeDay(id: id, studentID: studentID)
  }
  func undoDayCompletion(id: UUID, studentID: UUID) async throws {
    try await base.undoDayCompletion(id: id, studentID: studentID)
  }
}

extension OfflineCompletionDeviceRegressionTests {
  @Test func finishLaterReceivesDeliveryWhileViewingAnotherPlan() async throws {
    let student = StudentDemoSeed.studentID
    let fixture = HandoffWorkoutFixture()
    var plan = FinishLaterDemo.now.plan(from: fixture.current)
    plan.handoff = fixture.current.handoff
    let day = plan.days[1]
    let plans = HandoffWorkoutRepository(current: plan, upcoming: fixture.upcoming)
    let logs = InMemoryStudentTrainingLogRepository(
      seed: FinishLaterDemo.now.logs(in: plan, studentID: student))
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) {
      .planned($0.plannedLog)
    }
    let harness = VideoUploadHarness()
    let session = StudentSetSyncSession(
      queue: queue, plans: plans, videos: harness.manager, onLogout: {})
    defer { session.stop() }
    let model = TodayWorkoutViewModel(plans: plans, logs: logs, setSyncQueue: queue)
    await model.load(dayID: day.id, studentID: student)
    let setID = try #require(model.currentDrafts?.first?.loggedSetID)
    var attachment = pendingVideo(setID: setID, student: student, day: day)
    try await harness.repository.save(attachment)
    await model.requestFinish()
    await model.confirmFinish(skipReminder: false, later: true)
    model.completionPhase = nil
    await model.browseAdjacentPlan(forward: true)
    attachment.status = .uploaded
    try await harness.repository.save(attachment)
    await queue.videoCompletion?.refresh()
    let result = try #require(queue.videoCompletion?.completed[day.id])
    await model.receiveVideoCompletion()
    #expect(model.displayedPlan?.cycleID == fixture.upcoming.cycleID)
    // This repository still returns the plan from before delivery.
    await model.returnToCurrentPlan()
    let original = try #require(model.displayedPlan?.days.first { $0.id == day.id })
    #expect(original.completedAt == result.completedAt)
    #expect(model.openSetCount(for: original) == 7)
  }

  @Test(arguments: [false, true], [false, true])
  func finishLaterKeepsTheOriginalDayWhenSwitchingDuringDelivery(video: Bool, later: Bool)
    async throws
  {
    let student = StudentDemoSeed.studentID
    let plan = StudentAddedTestPlan.unsettledDemo()
    let day = plan.days[0]
    let next = plan.days[1]
    let sent = Date.now
    let delivered = sent.addingTimeInterval(60)
    let plans = InMemoryStudentPlanRepository(
      store: TestStudentPlanStore(seed: [student: plan]), now: { delivered })
    let logs = InMemoryStudentTrainingLogRepository()
    var online = video
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) { record in
      guard online else { throw URLError(.notConnectedToInternet) }
      return .planned(try await logs.recordSet(record.plannedLog))
    }
    let harness = VideoUploadHarness()
    let session = StudentSetSyncSession(
      queue: queue, plans: plans, videos: harness.manager, onLogout: {})
    defer { session.stop() }
    let model = TodayWorkoutViewModel(
      plans: plans, logs: logs, setSyncQueue: queue, now: { sent })
    await model.load(dayID: day.id, studentID: student)
    #expect(await model.commitSet(rowIndex: 0))
    await queue.drain()
    let remaining = TrainingSetProgress(model.currentDrafts ?? []).remaining
    #expect(remaining > 0)
    var attachment = pendingVideo(
      setID: model.currentDrafts?.first?.loggedSetID, student: student, day: day)
    if video { try await harness.repository.save(attachment) }
    await model.requestFinish()
    await model.confirmFinish(skipReminder: false, later: later)
    #expect(model.completionPhase == .celebration)
    model.completionPhase = nil
    await model.load(dayID: next.id, studentID: student)
    let checkOriginalDay = deliveryCheck(
      model, day: day, next: next, remaining: later ? remaining : 0)
    try checkOriginalDay(sent)
    model.applyPlanProjection(plan)
    try checkOriginalDay(sent)
    online = true
    if video {
      attachment.status = .uploaded
      try await harness.repository.save(attachment)
    }
    await queue.drain()
    await queue.videoCompletion?.refresh()
    await model.receiveVideoCompletion()
    try checkOriginalDay(delivered)
  }

  private func deliveryCheck(
    _ model: TodayWorkoutViewModel, day: StudentPlanDay, next: StudentPlanDay, remaining: Int
  ) -> @MainActor (Date) throws -> Void {
    let selectedRows = model.currentDrafts
    return { time in
      let original = try #require(model.displayedPlan?.days.first { $0.id == day.id })
      #expect(original.completedAt == time)
      #expect(original.completionSource == "manual")
      #expect(model.planDays.first { $0.id == day.id } == original)
      #expect(model.openSetCount(for: original) == remaining)
      #expect(model.currentDay?.id == next.id)
      #expect(model.currentDrafts == selectedRows)
      #expect(model.completionPhase == nil)
    }
  }

  @Test(arguments: [false, true])
  func finishLaterRetryUsesVisibleFillForTheSameChoice(hadOverride: Bool) async throws {
    let student = StudentDemoSeed.studentID
    let plan = StudentAddedTestPlan.unsettledDemo()
    let day = plan.days[0]
    let plans = OfflineTogglePlanRepository(
      base: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])))
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) {
      .planned($0.plannedLog)
    }
    let model = TodayWorkoutViewModel(
      plans: plans, logs: InMemoryStudentTrainingLogRepository(), setSyncQueue: queue)
    await model.load(dayID: day.id, studentID: student)
    let row = try #require(model.currentDrafts?.first)
    let fill = [
      DayCompletionFill(
        planExerciseID: row.planExerciseID, setIndex: row.prescribed.setIndex,
        weightKg: 80, reps: 5, rpe: nil)
    ]
    try queue.completionGate.request(dayID: day.id, fill: hadOverride ? fill : [])
    model.updateWeight(rowIndex: 0, weight: 95)
    model.updateReps(rowIndex: 0, reps: 5)
    #expect(await model.completeCurrentDay())
    let expected = DayCompletionFill(
      planExerciseID: row.planExerciseID, setIndex: row.prescribed.setIndex,
      weightKg: 95, reps: 5, rpe: row.actualRPE)
    #expect(plans.sentFills == [[expected]])
    let saved = try #require(model.currentDrafts?.first)
    #expect(saved.actualWeight == 95)
    let review = WorkoutCompletionPresentation(
      day: day, drafts: [saved], references: [:], weekCode: "W1D1", coachName: nil)
    #expect(review.totalVolumeText == "475")
  }

  @Test func finishLaterAutomaticRetryKeepsPersistedFill() async throws {
    let student = StudentDemoSeed.studentID
    let plan = StudentAddedTestPlan.unsettledDemo()
    let day = plan.days[0]
    let plans = OfflineTogglePlanRepository(
      base: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])))
    let storage = MemorySetSyncStorage()
    let gate = try WorkoutCompletionGate(studentID: student, storage: storage)
    let fill = [
      DayCompletionFill(
        planExerciseID: day.exercises[0].id, setIndex: 0, weightKg: 80, reps: 5, rpe: nil)
    ]
    try gate.request(dayID: day.id, fill: fill)
    let queue = try SetSyncQueue(studentID: student, storage: storage) { .planned($0.plannedLog) }
    let session = StudentSetSyncSession(queue: queue, plans: plans, onLogout: {})
    session.start()
    defer { session.stop() }
    try await waitForSetSync { queue.completionGate.pendingDays.isEmpty }
    #expect(plans.sentFills == [fill])
  }

  @Test func finishLaterExplicitFillAfterFailedAutomaticCompletion() async throws {
    let student = StudentDemoSeed.studentID
    let plan = StudentAddedTestPlan.unsettledDemo()
    let day = plan.days[0]
    let plans = OfflineTogglePlanRepository(
      base: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])))
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) {
      .planned($0.plannedLog)
    }
    let model = TodayWorkoutViewModel(
      plans: plans, logs: InMemoryStudentTrainingLogRepository(), setSyncQueue: queue)
    await model.load(dayID: day.id, studentID: student)
    try queue.completionGate.request(dayID: day.id)
    #expect(await model.completeCurrentDay())
    #expect(plans.sentFills == [[]])
    #expect(model.currentDrafts?.allSatisfy(\.completed) == true)
  }

  @Test(arguments: [false, true])
  func finishLaterRestoresManualIntentAndNeverFills(video: Bool) async throws {
    let student = StudentDemoSeed.studentID
    let plan = StudentAddedTestPlan.unsettledDemo()
    let day = plan.days[0]
    let storage = MemorySetSyncStorage()
    let logs = InMemoryStudentTrainingLogRepository()
    let plans = OfflineTogglePlanRepository(
      base: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])))
    let queue = try SetSyncQueue(studentID: student, storage: storage) { record in
      guard video else { throw URLError(.notConnectedToInternet) }
      return .planned(try await logs.recordSet(record.plannedLog))
    }
    let harness = VideoUploadHarness()
    let session = StudentSetSyncSession(
      queue: queue, plans: plans, videos: harness.manager, onLogout: {})
    let model = TodayWorkoutViewModel(plans: plans, logs: logs, setSyncQueue: queue)
    await model.load(dayID: day.id, studentID: student)
    #expect(await model.commitSet(rowIndex: 0))
    await queue.drain()
    var attachment = pendingVideo(
      setID: model.currentDrafts?.first?.loggedSetID, student: student, day: day)
    if video { try await harness.repository.save(attachment) }
    await model.requestFinish()
    await model.confirmFinish(skipReminder: true, later: true)
    #expect(model.currentDay?.completionSource == "manual")
    #expect(model.completionPhase == .celebration)
    #expect(queue.completionGate.pendingDays == [day.id])
    session.stop()
    let restored = try SetSyncQueue(studentID: student, storage: storage) { record in
      .planned(try await logs.recordSet(record.plannedLog))
    }
    let resumed = StudentSetSyncSession(
      queue: restored, plans: plans, videos: harness.manager, onLogout: {})
    defer { resumed.stop() }
    let reopened = TodayWorkoutViewModel(plans: plans, logs: logs, setSyncQueue: restored)
    await reopened.load(dayID: day.id, studentID: student)
    #expect(reopened.currentDay?.completionSource == "manual")
    #expect(TrainingSetProgress(reopened.currentDrafts ?? []).done == 1)
    #expect(restored.completionGate.fill(dayID: day.id) == nil)
    #expect(plans.sentFills.isEmpty)
    if video {
      attachment.status = .uploaded
      try await harness.repository.save(attachment)
    }
    await restored.drain()
    await restored.videoCompletion?.refresh()
    await restored.videoCompletion?.refresh()
    #expect(restored.completionGate.pendingDays.isEmpty)
    #expect(plans.sentFills == [nil])
    #expect(try await plans.fetchDay(studentID: student, dayID: day.id)?.completedAt != nil)
  }

  private func pendingVideo(setID: UUID?, student: UUID, day: StudentPlanDay) -> VideoAttachment {
    VideoAttachment(
      id: UUID(), setLogID: setID ?? UUID(), studentID: student,
      status: .pending, contentType: "video/mp4", durationSeconds: 1, sizeBytes: 1,
      localFileName: "waiting.mp4", recordedAt: Date(), trainingDate: day.scheduledDate)
  }
}

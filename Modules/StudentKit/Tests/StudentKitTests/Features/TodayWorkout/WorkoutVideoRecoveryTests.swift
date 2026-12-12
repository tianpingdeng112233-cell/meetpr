import CoreModels
import Foundation
import Testing

@testable import StudentKit

@MainActor
@Test func completionFollowsTheLoggedSetAcrossRestartAndIgnoresOtherWorkouts() async throws {
  let student = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let day = plan.days[0]
  let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
  let storage = MemorySetSyncStorage()
  let queue = try SetSyncQueue(studentID: student, storage: storage) { .planned($0.plannedLog) }
  let harness = VideoUploadHarness()
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  let session = StudentSetSyncSession(
    queue: queue, plans: plans, videos: harness.manager, onLogout: {})
  let workout = TodayWorkoutViewModel(
    plans: plans, logs: InMemoryStudentTrainingLogRepository(), setSyncQueue: queue)
  await workout.load(dayID: day.id, studentID: student)
  _ = await workout.ensureLoggedSetID(rowIndex: 0)
  await queue.drain()
  let setID = try #require(workout.currentDrafts?.first?.loggedSetID)
  let legacy = VideoAttachment(
    id: UUID(), setLogID: setID, studentID: student, status: .failed,
    contentType: "video/mp4", durationSeconds: 1, sizeBytes: 1,
    recordedAt: day.scheduledDate.addingTimeInterval(600))
  try await harness.repository.save(legacy)
  queue.start()
  #expect(await workout.completeCurrentDay())
  #expect(try await plans.fetchDay(studentID: student, dayID: day.id)?.completedAt == nil)
  session.stop()
  let reopened = try SetSyncQueue(studentID: student, storage: storage) { .planned($0.plannedLog) }
  let coordinator = VideoCompletionCoordinator(
    queue: reopened, plans: plans, videos: harness.manager)
  await coordinator.refresh()
  #expect(reopened.completionGate.pendingDays == [day.id])
  let other = VideoAttachment(
    id: UUID(), setLogID: UUID(), studentID: student, status: .failed,
    contentType: "video/mp4", durationSeconds: 1, sizeBytes: 1,
    recordedAt: .now, trainingDate: day.scheduledDate)
  try await harness.repository.save(other)
  let replacement = VideoAttachment(
    id: UUID(), setLogID: setID, studentID: student, status: .uploaded,
    contentType: "video/mp4", durationSeconds: 1, sizeBytes: 1,
    recordedAt: legacy.recordedAt.addingTimeInterval(1), trainingDate: day.scheduledDate)
  try await harness.repository.save(replacement)
  await coordinator.refresh()
  #expect(reopened.completionGate.pendingDays.isEmpty)
  #expect(try await plans.fetchDay(studentID: student, dayID: day.id)?.completedAt != nil)
}

@MainActor
@Test func oldIntentRecoversPendingVideoByPrescriptionEvenAfterSetSync() async throws {
  let student = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let day = plan.days[0]
  let exercise = day.exercises[0]
  let set = try #require(exercise.prescribedSets.first)
  let logs = InMemoryStudentTrainingLogRepository()
  let saved = try await logs.recordSet(
    StudentSetLog(
      id: UUID(), studentID: student, planExerciseID: exercise.id, setIndex: set.setIndex,
      loggedAt: day.scheduledDate, weightKg: 50, reps: 3, completed: true))
  let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
  let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) { _ in .deleted
  }
  try queue.completionGate.request(dayID: day.id)
  try queue.completionGate.waitForVideos(
    dayID: day.id, trainingDate: day.scheduledDate, startedAt: .now)
  let harness = VideoUploadHarness()
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  var clip = VideoAttachment(
    id: UUID(), setLogID: UUID(), studentID: student, status: .failed, contentType: "video/mp4",
    durationSeconds: 1, sizeBytes: 1, recordedAt: .now, trainingDate: day.scheduledDate,
    pendingDraftID: set.id)
  try await harness.repository.save(clip)
  let coordinator = VideoCompletionCoordinator(
    queue: queue, plans: plans, videos: harness.manager)
  coordinator.recoveryLogs = logs
  await coordinator.refresh()
  #expect(try await plans.fetchDay(studentID: student, dayID: day.id)?.completedAt == nil)
  clip.pendingDraftID = nil
  clip.setLogID = saved.id
  clip.status = .uploaded
  try await harness.repository.save(clip)
  await coordinator.refresh()
  #expect(try await plans.fetchDay(studentID: student, dayID: day.id)?.completedAt != nil)
}

@MainActor
@Test func newExtraSetWhileWaitingAlsoNeedsItsVideoAfterRestart() async throws {
  let student = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let day = plan.days[0]
  let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
  let storage = MemorySetSyncStorage()
  let queue = try SetSyncQueue(studentID: student, storage: storage) { .planned($0.plannedLog) }
  var earlier = SetSyncQueueTests.draft()
  earlier.loggedSetID = UUID()
  try queue.completionGate.request(dayID: day.id)
  try queue.completionGate.waitForVideos(
    dayID: day.id, trainingDate: day.scheduledDate, startedAt: .now,
    scope: WorkoutVideoScope(drafts: [earlier]))
  var extra = SetSyncQueueTests.draft()
  extra.isExtra = true
  try queue.enqueue(dayID: day.id, trainingDate: day.scheduledDate, draft: extra)
  await queue.drain()
  let savedID = try #require(queue.records.first?.draft.loggedSetID)
  let harness = VideoUploadHarness()
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  var clip = VideoAttachment(
    id: UUID(), setLogID: savedID, studentID: student, status: .pending, contentType: "video/mp4",
    durationSeconds: 1, sizeBytes: 1, recordedAt: .now, trainingDate: day.scheduledDate)
  try await harness.repository.save(clip)
  let reopened = try SetSyncQueue(studentID: student, storage: storage) { _ in .deleted }
  let coordinator = VideoCompletionCoordinator(
    queue: reopened, plans: plans, videos: harness.manager)
  await coordinator.refresh()
  #expect(reopened.completionGate.pendingDays == [day.id])
  clip.status = .uploaded
  try await harness.repository.save(clip)
  await coordinator.refresh()
  #expect(reopened.completionGate.pendingDays.isEmpty)
}

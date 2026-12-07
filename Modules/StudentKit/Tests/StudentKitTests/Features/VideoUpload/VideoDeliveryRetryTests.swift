import CoreModels
import Foundation
import Testing

@testable import StudentKit

@Test func manualRetryResumesWithNeutralPresentation() async throws {
  let harness = VideoUploadHarness()
  let date = Date()
  let record = VideoAttachment(
    id: UUID(), setLogID: UUID(), studentID: UUID(), status: .pending,
    contentType: "video/mp4", durationSeconds: 30, sizeBytes: 100,
    localFileName: "retry.mp4", recordedAt: date, firstUploadFailureAt: date)
  try Data(repeating: 1, count: 100).write(to: harness.filesDirectory.appending(path: "retry.mp4"))
  try await harness.repository.save(record)
  await harness.service.setPartDelay(.milliseconds(100))
  await harness.manager.retry(attachmentID: record.id)
  let retrying = try #require(await harness.manager.attachments(studentID: record.studentID).first)
  #expect(!VideoDeliveryPresentation.hasFailure(retrying))
  let delivered = try await waitForStatus(harness.repository, id: record.id, oneOf: [.uploaded])
  #expect(delivered.setLogID == record.setLogID)
  #expect(!VideoDeliveryPresentation.hasFailure(delivered))
}

@Test func missingFileCanBeReplacedAndDeliveredToOriginalSet() async throws {
  let harness = VideoUploadHarness()
  let record = VideoAttachment(
    id: UUID(), setLogID: UUID(), studentID: UUID(), status: .pending,
    contentType: "video/mp4", durationSeconds: 5, sizeBytes: 100,
    localFileName: "deleted.mp4", recordedAt: Date(), firstUploadFailureAt: Date())
  let file = harness.filesDirectory.appending(path: "deleted.mp4")
  try Data([1]).write(to: file)
  try await harness.repository.save(record)
  try FileManager.default.removeItem(at: file)
  await harness.manager.retry(attachmentID: record.id)
  #expect(await harness.manager.attachments(studentID: record.studentID).first?.status == .failed)
  try await harness.manager.replaceMissingSource(
    attachmentID: record.id, sourceURL: harness.sourceURL)
  let delivered = try await waitForStatus(harness.repository, id: record.id, oneOf: [.uploaded])
  #expect(delivered.setLogID == record.setLogID)
  #expect(delivered.trainingDate == record.trainingDate)
  #expect(delivered.durationSeconds == 30)
}

@Test func pendingMissingVideoRetainsDraftIdentityAndBindsAfterReplacement() async throws {
  let harness = VideoUploadHarness()
  let draftID = UUID()
  let date = Date(timeIntervalSince1970: 1_794_000_000)
  let pending = try await harness.manager.retainForSet(
    sourceURL: harness.sourceURL, draftID: draftID, studentID: UUID(), trainingDate: date)
  let retained = try #require(await harness.manager.retainedSourceURL(recordID: pending.id))
  try FileManager.default.removeItem(at: retained)
  await harness.manager.retry(attachmentID: pending.id)
  try await harness.manager.replaceMissingSource(
    attachmentID: pending.id, sourceURL: harness.sourceURL)
  let restored = try #require(try await harness.repository.fetch(id: pending.id))
  #expect(restored.pendingDraftID == draftID)
  #expect(restored.trainingDate == date)
  let canonicalID = UUID()
  _ = try await harness.manager.bindPending(recordID: pending.id, setLogID: canonicalID)
  let delivered = try await waitForStatus(harness.repository, id: pending.id, oneOf: [.uploaded])
  #expect(delivered.setLogID == canonicalID)
  #expect(delivered.pendingDraftID == nil)
}

@Test @MainActor func networkRestorationWakesPendingSetWithoutManualRetry() async throws {
  let harness = VideoUploadHarness()
  let clock = SetSyncTestClock()
  let student = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let day = plan.days[0]
  let logs = InMemoryStudentTrainingLogRepository()
  let sender = SetSyncSender(logs: logs, videos: harness.manager)
  var attempts = 0
  let queue = try SetSyncQueue(
    studentID: student, storage: MemorySetSyncStorage(),
    sleep: { _ in await clock.sleep() },
    send: { record in
      attempts += 1
      if attempts == 1 { throw URLError(.timedOut) }
      return try await sender.send(record)
    })
  defer {
    queue.stop()
    clock.advance()
  }
  let workout = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
    logs: logs, setSyncQueue: queue)
  await workout.load(dayID: day.id, studentID: student)
  let draft = try #require(workout.currentDrafts?.first)
  #expect(await workout.commitSet(rowIndex: 0))
  let pending = try await harness.manager.retainForSet(
    sourceURL: harness.sourceURL, draftID: draft.id, studentID: student,
    trainingDate: day.scheduledDate, slot: draft.pendingVideoSlot)
  let videos = VideoAttachmentViewModel(manager: harness.manager)
  await videos.start(studentID: student)
  queue.start()
  await clock.waitUntilSleeping()
  #expect(attempts == 1)

  #expect(!VideoDeliveryPresentation.hasFailure(pending))
  queue.networkRestored()

  try await waitForSetSync {
    queue.pendingCount == 0 && workout.currentDrafts?.first?.loggedSetID != nil
  }
  let delivered = try await waitForStatus(harness.repository, id: pending.id, oneOf: [.uploaded])
  #expect(attempts == 2)
  #expect(delivered.pendingDraftID == nil)
  #expect(delivered.setLogID == workout.currentDrafts?.first?.loggedSetID)
  #expect(videos.lastErrorMessage == nil)
}

@Test func manualRetryOfFivePartRecordingKeepsSessionAndFirstTwoETags() async throws {
  let harness = VideoUploadHarness(exporter: MockVideoExporter(exportedBytes: 5 * 1024))
  await harness.service.setDeterministicFailures([3: 1])
  let created = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  let failed = try await waitForStatus(harness.repository, id: created.id, oneOf: [.failed])
  #expect(failed.uploadedParts.map(\.partNumber) == [1, 2])
  try await waitUntil { await harness.manager.activeUploads[created.id] == nil }
  await harness.manager.retry(attachmentID: created.id)
  let delivered = try await waitForStatus(harness.repository, id: created.id, oneOf: [.uploaded])
  #expect(delivered.remoteAttachmentID == failed.remoteAttachmentID)
  #expect(await harness.service.calls.filter { $0.hasPrefix("initiate:") }.count == 1)
  #expect(await harness.service.partAttempts == [1: 1, 2: 1, 3: 2, 4: 1, 5: 1])
}

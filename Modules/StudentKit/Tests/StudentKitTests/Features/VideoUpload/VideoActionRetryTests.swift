import CoreModels
import Foundation
import Testing

@testable import StudentKit

@Test @MainActor func dayRetryIncludesLegacyDateAndSkipsUnrelatedFailures() async throws {
  let harness = VideoUploadHarness()
  let student = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let day = plan.days[0]
  let workout = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
    logs: InMemoryStudentTrainingLogRepository())
  await workout.load(dayID: day.id, studentID: student)
  #expect(await workout.commitSet(rowIndex: 0))
  let drafts = try #require(workout.currentDrafts)
  let setID = try #require(drafts.first?.loggedSetID)
  func failed(set: UUID, date: Date) async throws -> VideoAttachment {
    let record = VideoAttachment(
      id: UUID(), setLogID: set, studentID: student, status: .failed,
      contentType: "video/mp4", durationSeconds: 1, sizeBytes: 1, recordedAt: date)
    try Data([0]).write(to: await harness.manager.fileURL(for: record))
    try await harness.repository.save(record)
    return record
  }
  let legacy = try await failed(set: setID, date: day.scheduledDate.addingTimeInterval(600))
  let unrelated = try await failed(set: UUID(), date: day.scheduledDate)
  let videos = VideoAttachmentViewModel(manager: harness.manager)
  await videos.start(studentID: student)
  let banner = VideoDeliveryPresentation(
    drafts: drafts, trainingDate: day.scheduledDate, attachments: [legacy, unrelated])
  #expect(banner.failureCount == 1)

  await videos.retryFailures(studentID: student, workout: workout, trainingDate: day.scheduledDate)

  let result = try await waitForStatus(
    harness.repository, id: legacy.id, oneOf: [.uploaded, .failed])
  #expect(result.status == .uploaded)
  #expect(try await harness.repository.fetch(id: unrelated.id)?.status == .failed)
}

@Test(arguments: [false, true]) @MainActor
func rowRetryBindsPendingVideoToCanonicalSet(tooLong: Bool) async throws {
  let student = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let day = plan.days[0]
  let workout = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
    logs: InMemoryStudentTrainingLogRepository())
  await workout.load(dayID: day.id, studentID: student)
  #expect(await workout.commitSet(rowIndex: 0))
  let draft = try #require(workout.currentDrafts?.first)
  let canonical = try #require(draft.loggedSetID)
  let harness = VideoUploadHarness(exporter: MockVideoExporter(duration: tooLong ? 1_801 : 30))
  var record = try await harness.manager.retainForSet(
    sourceURL: harness.sourceURL, draftID: draft.id, studentID: student,
    trainingDate: day.scheduledDate)
  record.status = .failed
  try await harness.repository.save(record)
  let videos = VideoAttachmentViewModel(manager: harness.manager)
  videos.workoutForRetries = workout
  await videos.start(studentID: student)

  await videos.retry(setLogID: record.setLogID)

  let result = try await waitForStatus(
    harness.repository, id: record.id, oneOf: [.uploaded, .failed])
  if tooLong {
    #expect(result.status == .failed)
    #expect(result.pendingDraftID == draft.id)
    #expect(videos.lastErrorMessage != nil)
    #expect(await harness.manager.retainedSourceURL(recordID: record.id) != nil)
    return
  }
  #expect(result.status == .uploaded)
  #expect(result.setLogID == canonical)
  #expect(result.pendingDraftID == nil)
}

@Test(arguments: [true, false])
func diskFullPartFailureIsActionable(cocoaWrapper: Bool) async throws {
  let spaceError = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
  let error =
    cocoaWrapper
    ? NSError(
      domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError,
      userInfo: [NSUnderlyingErrorKey: spaceError]) : spaceError
  let harness = VideoUploadHarness()
  let writes = RecoveryLockedCounter()
  let manager = VideoUploadManager(
    service: harness.service, exporter: MockVideoExporter(), repository: harness.repository,
    configuration: VideoUploadHarness.testConfiguration(), filesDirectory: harness.filesDirectory,
    writeParts: { chunker, file, directory in
      writes.increment()
      if writes.value == 1 { throw error }
      _ = try chunker.writeParts(from: file, to: directory)
    })
  let record = try await manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  #expect(UploadFailureClassification.classify(error, at: .part) == .actionable)
  let failed = try await waitForStatus(harness.repository, id: record.id, oneOf: [.failed])
  #expect(failed.transfer.reportedCodes.contains("video.upload.part_disk_full"))
  #expect(!failed.transfer.hadNetworkFailure)
  #expect(await manager.retainedSourceURL(recordID: record.id) != nil)
  await manager.retry(attachmentID: record.id)
  let delivered = try await waitForStatus(harness.repository, id: record.id, oneOf: [.uploaded])
  #expect(delivered.setLogID == record.setLogID)
  #expect(writes.value == 2)
}

@Test(arguments: [false, true]) @MainActor
func notificationSkipsUnrelatedPendingDraft(missingSource: Bool) async throws {
  let student = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let day = plan.days[0]
  let workout = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
    logs: InMemoryStudentTrainingLogRepository())
  await workout.load(dayID: day.id, studentID: student)
  let harness = VideoUploadHarness()
  var record = try await harness.manager.retainForSet(
    sourceURL: harness.sourceURL, draftID: UUID(), studentID: student,
    trainingDate: day.scheduledDate.addingTimeInterval(-86400))
  record.status = .failed
  try await harness.repository.save(record)
  if missingSource {
    let url = try #require(await harness.manager.retainedSourceURL(recordID: record.id))
    try FileManager.default.removeItem(at: url)
  }
  let videos = VideoAttachmentViewModel(manager: harness.manager)
  await videos.start(studentID: student)
  await videos.retryFailures(studentID: student, workout: workout)
  #expect(videos.lastErrorMessage == nil)
  #expect(videos.missingAttachment == nil)
  #expect(
    try await harness.repository.fetch(id: record.id)?.pendingDraftID == record.pendingDraftID)
}

@Test func missingForegroundChunkRegeneratesAndDeliversWithoutFailure() async throws {
  let harness = VideoUploadHarness()
  let writes = RecoveryLockedCounter()
  let uploader = BackgroundVideoPartUploader(sessionIdentifier: UUID().uuidString)
  await harness.service.setPartReader { file in
    if FileManager.default.fileExists(atPath: file.path) {
      #expect(try Data(contentsOf: file) == Data([0xAB]))
    } else {
      _ = try await uploader.upload(
        to: try #require(URL(string: "https://oss.test/1")), from: file,
        identifier: .init(recordID: UUID(), partNumber: 1, generation: 1))
    }
  }
  let manager = VideoUploadManager(
    service: harness.service, exporter: MockVideoExporter(exportedBytes: 1),
    repository: harness.repository,
    configuration: VideoUploadHarness.testConfiguration(), filesDirectory: harness.filesDirectory,
    retryScheduler: UploadRetryScheduler(backoffSeconds: [0.01], timeBoxSeconds: 60),
    writeParts: { chunker, file, directory in
      let parts = try chunker.writeParts(from: file, to: directory)
      writes.increment()
      if writes.value == 1 { try FileManager.default.removeItem(at: #require(parts.first)) }
    })
  let events = await manager.events()
  let record = try await manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  let terminal = try await waitForStatus(
    harness.repository, id: record.id, oneOf: [.uploaded, .failed])
  #expect(terminal.status == .uploaded)
  #expect(writes.value == 2)
  for await event in events {
    if case .updated(let updated, _) = event, updated.id == record.id {
      #expect(updated.status != .failed)
      if updated.status == terminal.status { break }
    }
  }
}

@Test @MainActor func replacementRetryWaitsForPendingSetDrafts() async throws {
  let student = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let date = plan.days[0].scheduledDate
  let workout = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
    logs: InMemoryStudentTrainingLogRepository())
  #expect(workout.currentDrafts == nil)
  let harness = VideoUploadHarness()
  var pending = try await harness.manager.retainForSet(
    sourceURL: harness.sourceURL, draftID: UUID(), studentID: student, trainingDate: date)
  pending.status = .failed
  try await harness.repository.save(pending)
  let videos = VideoAttachmentViewModel(manager: harness.manager)
  await videos.start(studentID: student)

  await videos.retryFailures(
    studentID: student, workout: workout, trainingDate: date, afterReplacement: true)

  #expect(videos.lastErrorMessage == nil)
  #expect(videos.missingAttachment == nil)
  #expect(try await harness.repository.fetch(id: pending.id) == pending)
}

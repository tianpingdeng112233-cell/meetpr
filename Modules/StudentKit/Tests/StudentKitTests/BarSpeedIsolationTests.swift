import CoreModels
import Foundation
import Testing

@testable import StudentKit

// Occupy the actual storage executor, including reads and association updates.
// The deadline only breaks a deadlock on regression, never orders the test.
private final class PausedSpeedDisk: @unchecked Sendable {
  private let lock = NSConditionLock(condition: 0)
  let started = AsyncStream<Void>.makeStream()

  func hold(_ store: isolated BarSpeedStore) -> Bool {
    started.continuation.finish()
    guard lock.lock(whenCondition: 1, before: Date.now.addingTimeInterval(5)) else { return false }
    lock.unlock()
    return true
  }

  func release() {
    lock.lock()
    lock.unlock(withCondition: 1)
  }
}

@MainActor @Test(.enabled(if: BarSpeedAccess.enabled), arguments: [true, false])
func barSpeedPausedDiskCannotDelayUploadOrReceipt(measured: Bool) async throws {
  let harness = VideoUploadHarness()
  let student = UUID()
  let draft = UUID()
  let set = UUID()
  defer {
    try? FileManager.default.removeItem(at: harness.filesDirectory)
    try? FileManager.default.removeItem(
      at: URL.applicationSupportDirectory.appending(path: "BarSpeed/\(student)"))
  }
  let reading = try await barSpeedReading(student: student, draft: draft)
  let submission = VideoSubmission(studentID: student, target: nil, speedSet: reading.set)
  submission.speedRecord = reading
  let disk = PausedSpeedDisk()
  let blocked = Task { await disk.hold(.shared) }
  defer { disk.release() }
  for await _ in disk.started.stream {}
  let model = VideoAttachmentViewModel(manager: harness.manager)
  let events = await harness.manager.events()
  await model.attach(
    sourceURL: harness.sourceURL, draftID: draft, studentID: student, trainingDate: .now,
    speed: measured ? submission : nil, resolveSetLogID: { set })
  let video = try #require(await harness.manager.attachments(studentID: student).first)
  await harness.manager.activeUploads[video.id]?.value
  let receipt = try #require(try await harness.repository.fetch(id: video.id))
  try #require(receipt.status == .uploaded)
  for await event in events {
    if case .updated(let record, _) = event, record.id == video.id, record.status == .uploaded {
      break
    }
  }
  disk.release()
  #expect(await blocked.value)
  #if MEETPR_VBT
    await harness.manager.speedWork?.value
  #endif
  let remote = try #require(receipt.remoteAttachmentID)
  let stored = await BarSpeedStore.shared.load(student: student, video: remote)
  #expect(stored?.set.setID == (measured ? set : nil))
}

@MainActor @Test(.enabled(if: BarSpeedAccess.enabled))
func barSpeedFormalReplacementCommitsNewReading() async throws {
  let harness = VideoUploadHarness()
  let student = UUID()
  defer {
    try? FileManager.default.removeItem(at: harness.filesDirectory)
    try? FileManager.default.removeItem(
      at: URL.applicationSupportDirectory.appending(path: "BarSpeed/\(student)"))
  }
  let old = try await barSpeedReading(student: student, draft: UUID())
  let video = VideoAttachment(
    id: UUID(), setLogID: old.set.setID, studentID: student, status: .failed,
    contentType: "video/mp4", durationSeconds: 1, sizeBytes: 1, localFileName: nil,
    recordedAt: .now)
  try await harness.repository.save(video)
  try await BarSpeedStore.shared.save(old, video: video.id)
  let replacement = try #require(
    BarSpeedReplacement(video: video, set: old.set, badge: .init(weightKg: 80, reps: 5)))
  var wrong = old.set
  wrong.setID = UUID()
  #expect(BarSpeedReplacement(video: video, set: wrong, badge: replacement.badge) == nil)
  let submission = replacement.submission
  #expect(submission.speedSet == old.set)
  let fresh = BarSpeedRecord(set: old.set, request: barSpeedSample, result: old.result)
  submission.speedRecord = fresh
  let model = VideoAttachmentViewModel(manager: harness.manager)
  model.missingAttachment = video
  let restored = await model.restoreMissingVideo(
    video, sourceURL: harness.sourceURL, speed: submission)
  #expect(restored)
  await harness.manager.activeUploads[video.id]?.value
  #if MEETPR_VBT
    await harness.manager.speedWork?.value
  #endif
  let delivered = try #require(try await harness.repository.fetch(id: video.id))
  #expect(delivered.status == .uploaded)
  let remote = try #require(delivered.remoteAttachmentID)
  #expect(await BarSpeedStore.shared.load(student: student, video: remote)?.id == fresh.id)
  #expect(await BarSpeedStore.shared.load(student: student, video: video.id)?.id == fresh.id)
}

@MainActor @Test(.enabled(if: BarSpeedAccess.enabled))
func barSpeedPendingReplacementCanMeasureBeforeUpload() async throws {
  let harness = VideoUploadHarness()
  let owner = UUID()
  let draft = UUID()
  let canonical = UUID()
  defer {
    try? FileManager.default.removeItem(at: harness.filesDirectory)
    try? FileManager.default.removeItem(
      at: URL.applicationSupportDirectory.appending(path: "BarSpeed/\(owner)"))
  }
  let pending = try await harness.manager.retainForSet(
    sourceURL: harness.sourceURL, draftID: draft, studentID: owner, trainingDate: .now)
  let source = try #require(await harness.manager.retainedSourceURL(recordID: pending.id))
  try FileManager.default.removeItem(at: source)
  let reading = try await barSpeedReading(student: owner, draft: draft)
  let replacement = try #require(
    BarSpeedReplacement(video: pending, set: reading.set, badge: .init(weightKg: 80, reps: 5)))
  replacement.submission.speedRecord = reading
  let model = VideoAttachmentViewModel(manager: harness.manager)
  let restored = await model.restoreMissingVideo(
    pending, sourceURL: harness.sourceURL, speed: replacement.submission)
  try #require(restored)
  _ = try await harness.manager.bindPending(recordID: pending.id, setLogID: canonical)
  await harness.manager.activeUploads[pending.id]?.value
  let delivered = try #require(try await harness.repository.fetch(id: pending.id))
  #expect(delivered.status == .uploaded)
  let replay = try #require(await harness.manager.barSpeedReplay(delivered))
  #expect(replay.record.id == reading.id)
  #expect(replay.record.set.setID == canonical)
}

@MainActor @Test(.enabled(if: BarSpeedAccess.enabled))
func barSpeedUnmeasuredRetakeRetiresOldReading() async throws {
  let harness = VideoUploadHarness()
  let owner = UUID()
  let canonical = UUID()
  defer {
    try? FileManager.default.removeItem(at: harness.filesDirectory)
    try? FileManager.default.removeItem(
      at: URL.applicationSupportDirectory.appending(path: "BarSpeed/\(owner)"))
  }
  let old = try await barSpeedReading(student: owner, draft: canonical)
  let video = VideoAttachment(
    id: UUID(), setLogID: canonical, studentID: owner, remoteAttachmentID: UUID(),
    status: .uploaded, contentType: "video/mp4", durationSeconds: 1, sizeBytes: 1,
    localFileName: nil, recordedAt: .now)
  try await harness.repository.save(video)
  try await BarSpeedStore.shared.save(old, video: video.id)
  let model = VideoAttachmentViewModel(manager: harness.manager)
  await model.attach(
    sourceURL: harness.sourceURL, draftID: UUID(), studentID: owner, trainingDate: .now,
    resolveSetLogID: { canonical })
  let current = try #require(await harness.manager.attachments(studentID: owner).first)
  try #require(current.id != video.id)
  await harness.manager.activeUploads[current.id]?.value
  #expect(try await harness.repository.fetch(id: current.id)?.status == .uploaded)
  #expect(await harness.manager.barSpeedReplay(current) == nil)
  #expect(await harness.manager.barSpeedReplay(video) == nil)
  #expect(await BarSpeedStore.shared.history(for: old.set).isEmpty)
}

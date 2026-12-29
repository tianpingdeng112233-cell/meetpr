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
  defer { BarSpeedSet.remember(nil, for: video) }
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

@Test(.enabled(if: BarSpeedAccess.enabled))
func barSpeedOpenReplayRechecksDayAndOriginal() async throws {
  let harness = VideoUploadHarness()
  let student = UUID()
  defer {
    try? FileManager.default.removeItem(at: harness.filesDirectory)
    try? FileManager.default.removeItem(
      at: URL.applicationSupportDirectory.appending(path: "BarSpeed/\(student)"))
  }
  let day = Calendar.current.startOfDay(for: .now)
  let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: day))
  let clock = RecoveryLockedCounter()
  let manager = VideoUploadManager(
    service: harness.service, exporter: MockVideoExporter(), repository: harness.repository,
    filesDirectory: harness.filesDirectory, now: { clock.value == 0 ? day : tomorrow })
  let reading = try await barSpeedReading(student: student, draft: UUID())
  let video = VideoAttachment(
    id: UUID(), setLogID: reading.set.setID, studentID: student, status: .uploaded,
    contentType: "video/mp4", durationSeconds: 5, sizeBytes: 1, localFileName: nil,
    recordedAt: day)
  let url = await manager.sourceFileURL(recordID: video.id, pathExtension: "mov")
  try Data([1]).write(to: url)
  BarSpeedSet.remember(reading.set, for: video)
  defer { BarSpeedSet.remember(nil, for: video) }
  let open = try #require(await manager.barSpeedReplay(video))
  #expect(open.source != nil)
  try FileManager.default.removeItem(at: url)
  #expect(open.source == nil)
  try Data([1]).write(to: url)
  #expect(open.source != nil)
  clock.increment()
  #expect(open.source == nil)
  #expect(await manager.barSpeedReplay(video) == nil)
  try await BarSpeedStore.shared.save(reading, video: video.id)
  #expect(await manager.barSpeedReplay(video)?.record == reading)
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
  defer { BarSpeedSet.remember(nil, for: video) }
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
  #expect(BarSpeedSet.pending(for: delivered) == old.set)
  #expect(await BarSpeedStore.shared.load(student: student, video: video.id)?.id == fresh.id)
}

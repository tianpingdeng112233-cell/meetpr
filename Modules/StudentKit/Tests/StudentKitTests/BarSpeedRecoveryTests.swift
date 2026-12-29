import AVFoundation
import CoreModels
import Foundation
import RepositoryContracts
import Testing

@testable import StudentKit

func barSpeedReading(student: UUID, draft: UUID) async throws -> BarSpeedRecord {
  let result = try await SampleBarSpeedEngine(step: .zero).analyze(barSpeedSample) { _ in }
  return BarSpeedRecord(
    set: .init(
      studentID: student, setID: draft, exerciseID: UUID(), family: .bench,
      weight: 80, reps: 5, order: 1),
    request: barSpeedSample, result: result)
}

@MainActor @Test func barSpeedCancelledTrimCannotPublishLateMeasurement() async throws {
  struct LateExport: VideoTrimExporting {
    func export(sourceURL: URL, selection: VideoTrimSelection) async throws -> URL {
      try makeTemporaryVideoSource()
    }
  }
  let owner = UUID()
  let measurement = try await barSpeedReading(student: owner, draft: UUID())
  let submission = VideoSubmission(studentID: owner, target: nil)
  let session = VideoTrimSession(
    sourceURL: try makeTemporaryVideoSource(), maxDurationSeconds: 120, submission: submission,
    onSave: { _ in Issue.record("Cancelled trim was saved") }, onCancel: {}, onFailure: {})
  session.cancelled()
  await session.exportTrim(
    selection: .init(sourceDurationSeconds: 1, maxDurationSeconds: 120),
    measurement: measurement, using: LateExport())
  #expect(submission.speedRecord == nil)
}

@MainActor @Test(.enabled(if: BarSpeedAccess.enabled))
func barSpeedPendingMeasurementFollowsBindingAndRetake() async throws {
  let harness = VideoUploadHarness()
  let movie = try await VideoExportFixture.make(.init(frameCount: 30))
  let owner = UUID()
  let draft = UUID()
  let canonical = UUID()
  defer {
    movie.remove()
    try? FileManager.default.removeItem(at: harness.filesDirectory)
    try? FileManager.default.removeItem(
      at: URL.applicationSupportDirectory.appending(
        path: "BarSpeed/\(owner.uuidString)"))
  }
  let first = try await barSpeedReading(student: owner, draft: draft)
  let submission = VideoSubmission(studentID: owner, target: nil, speedSet: first.set)
  let model = VideoAttachmentViewModel(manager: harness.manager)
  await model.attach(
    sourceURL: movie.sourceURL, draftID: draft, studentID: owner, trainingDate: .now,
    speed: submission, resolveSetLogID: { nil })
  let pending = try #require(await harness.manager.attachments(studentID: owner).first)
  defer { BarSpeedSet.remember(nil, for: pending) }
  let replay = try #require(await harness.manager.barSpeedReplay(pending))
  #expect(replay.source?.selection.durationSeconds ?? 0 > 0)
  try await replay.save(first)
  _ = try await harness.manager.bindPending(recordID: pending.id, setLogID: canonical)
  let delivered = try await waitForStatus(harness.repository, id: pending.id, oneOf: [.uploaded])
  let store = BarSpeedStore.shared
  await harness.manager.cleanRetainedVideos(studentID: owner)
  let remote = try #require(delivered.remoteAttachmentID)
  #expect(await store.load(student: owner, video: remote)?.set.setID == canonical)
  // Local attachment eviction must not be required to deduplicate a later retake.
  try await harness.repository.delete(id: pending.id)
  let retake = try await barSpeedReading(student: owner, draft: canonical)
  try await store.save(retake, video: UUID())
  #expect(await store.load(student: owner, video: remote) == nil)
}

@Test func barSpeedMissingReplacementRespectsBuildFlag() async throws {
  let harness = VideoUploadHarness()
  let owner = UUID()
  defer {
    try? FileManager.default.removeItem(at: harness.filesDirectory)
    try? FileManager.default.removeItem(
      at: URL.applicationSupportDirectory.appending(
        path: "BarSpeed/\(owner.uuidString)"))
  }
  let draft = UUID()
  let pending = try await harness.manager.retainForSet(
    sourceURL: harness.sourceURL, draftID: draft, studentID: owner, trainingDate: .now)
  let original = try #require(await harness.manager.retainedSourceURL(recordID: pending.id))
  try FileManager.default.removeItem(at: original)
  let measurement = try await barSpeedReading(student: owner, draft: draft)
  try await BarSpeedStore.shared.save(measurement, video: pending.id)
  try await harness.manager.replaceMissingSource(
    attachmentID: pending.id, sourceURL: harness.sourceURL)
  #if MEETPR_VBT
    await harness.manager.speedWork?.value
  #endif
  let saved = await BarSpeedStore.shared.load(student: owner, video: pending.id)
  #expect(saved == (BarSpeedAccess.enabled ? nil : measurement))
}

@MainActor @Test(.enabled(if: BarSpeedAccess.enabled))
func barSpeedRemoteLinkRepairedAfterInterruptedDelivery() async throws {
  let harness = VideoUploadHarness()
  let owner = UUID()
  let remote = UUID()
  let set = UUID()
  let id = UUID()
  defer {
    try? FileManager.default.removeItem(at: harness.filesDirectory)
    try? FileManager.default.removeItem(
      at: URL.applicationSupportDirectory.appending(
        path: "BarSpeed/\(owner.uuidString)"))
  }
  let stored = try await barSpeedReading(student: owner, draft: set)
  let store = BarSpeedStore.shared
  try await store.save(stored, video: id)
  let video = VideoAttachment(
    id: id, setLogID: set, studentID: owner, remoteAttachmentID: remote, status: .uploaded,
    contentType: "video/mp4", durationSeconds: 2, sizeBytes: 2,
    localFileName: nil, recordedAt: .now, uploadedAt: .now)
  try await harness.repository.save(video)
  #expect(await store.load(student: owner, video: remote) == nil)
  await harness.manager.cleanRetainedVideos(studentID: owner)
  #expect(await store.load(student: owner, video: remote) == stored)
  let replay = BarSpeedReplay(video: id, record: nil, source: nil, manager: harness.manager)
  let later = try await barSpeedReading(student: owner, draft: set)
  try await replay.save(later)
  #expect(await store.load(student: owner, video: remote) == later)
}

private actor RejectingReplacement: VideoAttachmentRepository {
  let record: VideoAttachment
  init(record: VideoAttachment) { self.record = record }
  func save(_ attachment: VideoAttachment) throws { throw CocoaError(.fileWriteOutOfSpace) }
  func fetch(id: UUID) -> VideoAttachment? { id == record.id ? record : nil }
  func fetchAll(studentID: UUID) -> [VideoAttachment] { [record] }
  func fetch(setLogID: UUID) -> [VideoAttachment] { [record] }
  func delete(id: UUID) {}
  func playbackURL(for attachment: VideoAttachment) -> URL? { nil }
  func persistUploadedPart(
    _ part: VideoUploadedPart, recordID: UUID, expectedUploadGeneration: Int
  ) -> VideoAttachment? { nil }
}

@Test func barSpeedFailedReplacementRestoresPriorReading() async throws {
  let harness = VideoUploadHarness()
  let owner = UUID()
  defer {
    try? FileManager.default.removeItem(at: harness.filesDirectory)
    try? FileManager.default.removeItem(
      at: URL.applicationSupportDirectory.appending(path: "BarSpeed/\(owner.uuidString)"))
  }
  let pending = VideoAttachment(
    id: UUID(), setLogID: UUID(), studentID: owner, status: .failed,
    contentType: "video/mp4", durationSeconds: 5, sizeBytes: 100,
    localFileName: "missing.mp4", recordedAt: .now)
  let manager = VideoUploadManager(
    service: harness.service, exporter: MockVideoExporter(),
    repository: RejectingReplacement(record: pending), filesDirectory: harness.filesDirectory)
  let measurement = try await barSpeedReading(student: owner, draft: pending.setLogID)
  try await BarSpeedStore.shared.save(measurement, video: pending.id)
  let fresh = BarSpeedRecord(
    set: measurement.set, request: barSpeedSample, result: measurement.result)
  let handoff = BarSpeedHandoff(set: fresh.set, measurement: fresh) {}
  await #expect(throws: CocoaError.self) {
    try await manager.replaceMissingSource(
      attachmentID: pending.id, sourceURL: harness.sourceURL, handoff: handoff)
  }
  #if MEETPR_VBT
    await manager.speedWork?.value
  #endif
  #expect(await BarSpeedStore.shared.load(student: owner, video: pending.id) == measurement)
  #expect(FileManager.default.fileExists(atPath: harness.sourceURL.path))
}

@MainActor @Test func barSpeedFrameTimeUsesTheDisplayedSample() async throws {
  let movie = try await VideoExportFixture.make(.init(frameCount: 30))
  defer { movie.remove() }
  let context = try await barSpeedReading(student: UUID(), draft: UUID())
  let source = BarSpeedSource(
    set: context.set, original: movie.sourceURL,
    selection: VideoTrimSelection(sourceDurationSeconds: 1, maxDurationSeconds: 120))
  let frame = try await source.frame(at: 1)
  #expect(frame.actualTime.seconds < 1)
  #expect(frame.actualTime.seconds >= 0.9)
  #expect(abs(frame.actualTime.seconds * 30 - (frame.actualTime.seconds * 30).rounded()) < 0.001)
}

@Test func barSpeedBindingSurvivesFailedLegacyDeletion() async throws {
  let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let store = BarSpeedStore(root: root)
  let student = UUID()
  let reading = try await barSpeedReading(student: student, draft: UUID())
  let video = VideoAttachment(
    id: UUID(), setLogID: UUID(), studentID: student, status: .pending,
    contentType: "video/mp4", durationSeconds: 5, sizeBytes: 1,
    localFileName: nil, recordedAt: .now)
  try await store.save(reading, video: video.id)
  let stale = root.appending(path: "\(student)/\(reading.set.setID).\(video.id).json")
  try JSONEncoder().encode(reading).write(to: stale)
  let attempts = RecoveryLockedCounter()
  try await store.bind(video) { url in
    attempts.increment()
    guard attempts.value > 1 else { throw CocoaError(.fileWriteUnknown) }
    try FileManager.default.removeItem(at: url)
  }
  #expect(attempts.value == 1)
  let remote = UUID()
  try await store.link(student: student, video: video.id, remote: remote)
  #expect(await store.history(for: reading.set).map(\.set.setID) == [video.setLogID])
  #expect(await store.load(student: student, video: video.id)?.set.setID == video.setLogID)
  #expect(await store.load(student: student, video: remote)?.set.setID == video.setLogID)
}

@Test func barSpeedReopensDuplicateLegacyRecords() async throws {
  let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let student = UUID()
  let folder = root.appending(path: student.uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  let video = UUID()
  let remote = UUID()
  var reading = try await barSpeedReading(student: student, draft: UUID())
  try JSONEncoder().encode(reading).write(
    to: folder.appending(path: "\(reading.set.setID).\(video).json"))
  reading.set.setID = UUID()
  try JSONEncoder().encode(reading).write(
    to: folder.appending(path: "\(reading.set.setID).\(video).\(remote).json"))
  let store = BarSpeedStore(root: root)
  #expect(await store.history(for: reading.set).map(\.set.setID) == [reading.set.setID])
  try await store.link(student: student, video: video, remote: remote)
  let reopened = BarSpeedStore(root: root)
  #expect(await reopened.history(for: reading.set).count == 1)
  #expect(await reopened.load(student: student, video: video) == reading)
  #expect(await reopened.load(student: student, video: remote) == reading)
}

@MainActor @Test(.enabled(if: BarSpeedAccess.enabled))
func barSpeedSameDayUsesCurrentSetInHistoryAndTraining() async throws {
  let harness = VideoUploadHarness()
  let owner = UUID()
  defer {
    try? FileManager.default.removeItem(at: harness.filesDirectory)
    try? FileManager.default.removeItem(
      at: URL.applicationSupportDirectory.appending(path: "BarSpeed/\(owner)"))
  }
  var reading = try await barSpeedReading(student: owner, draft: UUID())
  reading.set.weight = 100
  let video = VideoAttachment(
    id: UUID(), setLogID: reading.set.setID, studentID: owner, status: .uploaded,
    contentType: "video/mp4", durationSeconds: 28, sizeBytes: 1,
    localFileName: nil, recordedAt: .now)
  try await harness.repository.save(video)
  let url = await harness.manager.sourceFileURL(recordID: video.id, pathExtension: "mov")
  try Data([1]).write(to: url)
  BarSpeedSet.remember(reading.set, for: video)
  defer { BarSpeedSet.remember(nil, for: video) }
  let history = CompletedVideoReplayModel(services: .init(manager: harness.manager), feedback: nil)
  await history.load(studentID: owner)
  let selected = try #require(history.historyVideo(setLogID: video.setLogID))
  history.open(selected, badge: .init(weightKg: 110, reps: 3), setLogID: video.setLogID)
  let replay = try #require(await history.speedReplay(for: selected))
  let source = try #require(replay.source)
  #expect(source.set.weight == 110)
  #expect(source.set.reps == 3)
  let request = source.request(trim: 0...28, circle: reading.circle, diameter: 0.45)
  #expect(request.expectedReps == 3)
  let training = await harness.manager.barSpeedReplay(video, current: .init(source.set))
  #expect(training?.source?.set == source.set)
  var wrong = source.set
  wrong.setID = UUID()
  #expect(await harness.manager.barSpeedReplay(video, current: .init(wrong)) == nil)
  reading.set = source.set
  try await replay.save(reading)
  let stored = await BarSpeedStore.shared.load(student: owner, video: video.id)
  #expect(stored?.set.weight == 110)
  #expect(stored?.set.reps == 3)
}

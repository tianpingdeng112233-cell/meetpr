import AVFoundation
import ChatUI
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
    sourceURL: try makeTemporaryVideoSource(),
    maxDurationSeconds: VideoUploadConfiguration.default.maxDurationSeconds, submission: submission,
    onSave: { _ in Issue.record("Cancelled trim was saved") }, onCancel: {}, onFailure: {})
  session.cancelled()
  await session.exportTrim(
    selection: .init(
      sourceDurationSeconds: 1,
      maxDurationSeconds: VideoUploadConfiguration.default.maxDurationSeconds),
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
  submission.speedRecord = first
  let model = VideoAttachmentViewModel(manager: harness.manager)
  await model.attach(
    sourceURL: movie.sourceURL, draftID: draft, studentID: owner, trainingDate: .now,
    speed: submission, resolveSetLogID: { nil })
  let pending = try #require(await harness.manager.attachments(studentID: owner).first)
  let replay = try #require(await harness.manager.barSpeedReplay(pending))
  #expect(replay.record == first)
  _ = try await harness.manager.bindPending(recordID: pending.id, setLogID: canonical)
  let delivered = try await waitForStatus(harness.repository, id: pending.id, oneOf: [.uploaded])
  let store = BarSpeedStore.shared
  #expect(await harness.manager.barSpeedReplay(delivered)?.record.set.setID == canonical)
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

private actor ReadOnlyVideoRepository: VideoAttachmentRepository {
  let record: VideoAttachment
  init(record: VideoAttachment) { self.record = record }
  func save(_ attachment: VideoAttachment) throws { throw CocoaError(.fileWriteOutOfSpace) }
  func fetch(id: UUID) -> VideoAttachment? { id == record.id ? record : nil }
  func fetchAll(studentID: UUID) -> [VideoAttachment] { [record] }
  func fetch(setLogID: UUID) -> [VideoAttachment] { [record] }
  func delete(id: UUID) {}
  func playbackURL(for attachment: VideoAttachment) -> URL? {
    guard let remote = attachment.remoteAttachmentID else { return nil }
    return URL(string: "https://video.invalid/\(remote).mp4")
  }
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
    repository: ReadOnlyVideoRepository(record: pending), filesDirectory: harness.filesDirectory)
  let measurement = try await barSpeedReading(student: owner, draft: pending.setLogID)
  try await BarSpeedStore.shared.save(measurement, video: pending.id)
  let fresh = BarSpeedRecord(
    set: measurement.set, request: barSpeedSample, result: measurement.result)
  let handoff = BarSpeedHandoff(measurement: fresh) {}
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
    selection: VideoTrimSelection(
      sourceDurationSeconds: 1,
      maxDurationSeconds: VideoUploadConfiguration.default.maxDurationSeconds))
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
func barSpeedTrimmedReplayKeepsTimeAfterLocalCleanup() async throws {
  let movie = try await VideoExportFixture.make(.init(frameCount: 90))
  let harness = VideoUploadHarness(exporter: AVFoundationVideoExporter())
  let owner = UUID()
  let canonical = UUID()
  defer {
    movie.remove()
    try? FileManager.default.removeItem(at: harness.filesDirectory)
    try? FileManager.default.removeItem(
      at: URL.applicationSupportDirectory.appending(path: "BarSpeed/\(owner)"))
  }
  let (upload, submission) = try await measuredTrim(movie, owner: owner)
  let draft = try #require(submission.speedSet?.setID)
  let model = VideoAttachmentViewModel(manager: harness.manager)
  await model.attach(
    sourceURL: upload, draftID: draft, studentID: owner, trainingDate: .now,
    speed: submission, resolveSetLogID: { canonical })
  let id = try #require(await harness.manager.attachments(studentID: owner).first?.id)
  await harness.manager.activeUploads[id]?.value
  let delivered = try #require(try await harness.repository.fetch(id: id))
  try #require(delivered.status == .uploaded)
  let remote = try #require(delivered.remoteAttachmentID)
  let history = CompletedVideoReplayModel(services: .init(manager: harness.manager), feedback: nil)
  await history.load(studentID: owner)
  let selected = try #require(history.historyVideo(setLogID: canonical))
  let local = try await history.source(for: selected)
  #expect(local.url.isFileURL)
  let duration = try await AVURLAsset(url: local.url).load(.duration).seconds
  #expect(abs(duration - 1.5) < 0.04)
  let replay = try #require(await history.speedReplay(for: selected))
  #expect(replay.record.set.weight == 110)
  #expect(replay.record.set.reps == 3)
  #expect(replay.record.set.setID == canonical)
  #expect(replay.record.trim == 1...2.5)
  let first = try #require(replay.record.result.reps.first)
  // 2.433 s into a 21.6 s sample fitted to 1.5 s. No original start offset.
  #expect(abs(first.bottom - 0.169) < 0.001)
  #expect(replay.record.result.frame(at: 0.04) != nil)
  #expect(await harness.manager.barSpeedReplay(delivered)?.record == replay.record)
  let tomorrow = VideoUploadManager(
    service: harness.service, exporter: MockVideoExporter(), repository: harness.repository,
    filesDirectory: harness.filesDirectory, now: { Date.now.addingTimeInterval(86_400) })
  await tomorrow.cleanRetainedVideos(studentID: owner)
  #expect(!FileManager.default.fileExists(atPath: local.url.path))
  try await checkRemotePlayback(harness, delivered: delivered, replay: replay)
  #expect(await history.speedReplay(for: .remote(remote))?.record == replay.record)
}

@MainActor private func measuredTrim(_ movie: VideoExportFixture, owner: UUID) async throws
  -> (URL, VideoSubmission)
{
  var selection = VideoTrimSelection(
    sourceDurationSeconds: 3,
    maxDurationSeconds: VideoUploadConfiguration.default.maxDurationSeconds)
  selection.moveStart(to: 1)
  selection.moveEnd(to: 2.5)
  let initial = try await barSpeedReading(student: owner, draft: UUID())
  let submission = VideoSubmission(studentID: owner, target: nil, speedSet: initial.set)
  let badge = VideoBadgeInfo(exerciseName: "Bench", weightKg: 110, reps: 3)
  let source = try #require(
    submission.speedSource(original: movie.sourceURL, selection: selection, badge: badge))
  let request = source.request(
    circle: .init(time: 1.2, x: 0.4, y: 0.4, radius: 0.1), diameter: 0.45)
  #expect(request.original == movie.sourceURL)
  #expect(request.expectedReps == 3)
  #expect(request.trim == 1...2.5)
  let output = try await SampleBarSpeedEngine(step: .zero).analyze(request) { _ in }
  let reading = BarSpeedRecord(set: source.set, request: request, result: output)
  var trimmed: URL?
  let session = VideoTrimSession(
    sourceURL: movie.sourceURL,
    maxDurationSeconds: VideoUploadConfiguration.default.maxDurationSeconds, submission: submission,
    onSave: { trimmed = $0 }, onCancel: {}, onFailure: { Issue.record("Trim failed") })
  let suite = UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  await session.exportTrim(selection: selection, measurement: reading, suggestionDefaults: defaults)
  let upload = try #require(trimmed)
  return (upload, submission)
}

@MainActor private func checkRemotePlayback(
  _ harness: VideoUploadHarness, delivered: VideoAttachment, replay: BarSpeedReplay
) async throws {
  let cleaned = try #require(try await harness.repository.fetch(id: delivered.id))
  #expect(cleaned.localFileName == nil)
  let remote = try #require(cleaned.remoteAttachmentID)
  let manager = VideoUploadManager(
    service: harness.service, exporter: MockVideoExporter(),
    repository: ReadOnlyVideoRepository(record: cleaned), filesDirectory: harness.filesDirectory)
  let history = CompletedVideoReplayModel(services: .init(manager: manager), feedback: nil)
  await history.load(studentID: cleaned.studentID)
  let selected = try #require(history.historyVideo(setLogID: cleaned.setLogID))
  let training = try await manager.playbackSource(attachmentID: cleaned.id, trainingReplay: true)
  #expect(training?.url.absoluteString == "https://video.invalid/\(remote).mp4")
  #expect(try await history.source(for: selected).url == training?.url)
  #expect(await manager.barSpeedReplay(cleaned)?.record == replay.record)
  #expect(await history.speedReplay(for: selected)?.record == replay.record)
}

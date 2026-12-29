import AVFoundation
import ChatUI
import CoreModels
import Foundation
import RepositoryContracts
import Testing

@testable import StudentKit

@MainActor @Test(.enabled(if: BarSpeedAccess.enabled))
func barSpeedReceiptFailureKeepsBothFilesUntilRetry() async throws {
  let harness = VideoUploadHarness()
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  let remote = harness.service.remoteAttachmentID
  let id = UUID()
  let video = VideoAttachment(
    id: id, setLogID: UUID(), studentID: UUID(), remoteAttachmentID: remote,
    status: .uploading, contentType: "video/mp4", durationSeconds: 5, sizeBytes: 1,
    localFileName: "\(id).mp4", recordedAt: .now, uploadGeneration: 1)
  let repository = ReceiptFailure(video: video)
  let manager = VideoUploadManager(
    service: harness.service, exporter: MockVideoExporter(), repository: repository,
    filesDirectory: harness.filesDirectory)
  _ = await manager.restoreUploadGeneration(from: video)
  let original = await manager.sourceFileURL(recordID: id, pathExtension: "mov")
  let rendition = await manager.fileURL(for: video)
  try Data([1]).write(to: original)
  try Data([2]).write(to: rendition)
  let measurement = try await barSpeedReading(student: video.studentID, draft: video.setLogID)
  BarSpeedSet.remember(measurement.set, for: video)
  defer { BarSpeedSet.remember(nil, for: video) }
  await #expect(throws: CocoaError.self) {
    _ = try await manager.complete(video, remoteID: remote, etags: [])
  }
  #expect(await !manager.needsReplacement(attachmentID: id))
  #expect(try Data(contentsOf: rendition) == Data([2]))
  #expect(try Data(contentsOf: original) == Data([1]))
  await harness.service.setCompleteError(VideoUploadCompleteConflict(status: .ready))
  _ = try await manager.complete(video, remoteID: remote, etags: [])
  #expect(await repository.fetch(id: id)?.status == .uploaded)
  #expect(try await manager.playbackSource(attachmentID: id)?.url == original)
}

private actor ReceiptFailure: VideoAttachmentRepository {
  private var video: VideoAttachment
  private var rejected = false
  init(video: VideoAttachment) { self.video = video }
  func save(_ attachment: VideoAttachment) throws {
    if attachment.status == .uploaded && !rejected {
      rejected = true
      throw CocoaError(.fileWriteOutOfSpace)
    }
    video = attachment
  }
  func fetch(id: UUID) -> VideoAttachment? { id == video.id ? video : nil }
  func fetchAll(studentID: UUID) -> [VideoAttachment] { [video] }
  func fetch(setLogID: UUID) -> [VideoAttachment] { [video] }
  func delete(id: UUID) {}
  func playbackURL(for attachment: VideoAttachment) -> URL? { nil }
  func persistUploadedPart(
    _ part: VideoUploadedPart, recordID: UUID, expectedUploadGeneration: Int
  ) -> VideoAttachment? { nil }
}

@Test(.enabled(if: BarSpeedAccess.enabled))
func barSpeedMetadataWriteFailureCannotBlockReplacement() async throws {
  let harness = VideoUploadHarness()
  let owner = UUID()
  let folder = URL.applicationSupportDirectory.appending(path: "BarSpeed/\(owner)")
  defer {
    try? FileManager.default.removeItem(at: harness.filesDirectory)
    try? FileManager.default.removeItem(at: folder)
  }
  let measurement = try await barSpeedReading(student: owner, draft: UUID())
  let pending = try await harness.manager.retainForSet(
    sourceURL: harness.sourceURL, draftID: measurement.set.setID, studentID: owner,
    trainingDate: .now)
  let original = try #require(await harness.manager.retainedSourceURL(recordID: pending.id))
  try FileManager.default.removeItem(at: original)
  try await BarSpeedStore.shared.save(measurement, video: pending.id)
  // An interrupted metadata rename left its destination occupied.
  let stale = folder.appending(path: "\(measurement.set.setID).\(pending.id).json.replacing")
  try Data([1]).write(to: stale)
  try await harness.manager.replaceMissingSource(
    attachmentID: pending.id, sourceURL: harness.sourceURL)
  _ = try await harness.manager.bindPending(recordID: pending.id, setLogID: UUID())
  await harness.manager.activeUploads[pending.id]?.value
  #expect(try await harness.repository.fetch(id: pending.id)?.status == .uploaded)
  #expect(await BarSpeedStore.shared.load(student: owner, video: pending.id) == nil)
}

@MainActor @Test(.enabled(if: BarSpeedAccess.enabled))
func barSpeedAlbumExportInterruptedWhileUploading() async throws {
  let harness = VideoUploadHarness()
  let fixture = try await VideoExportFixture.make(.init(frameCount: 30))
  let owner = UUID()
  defer {
    fixture.remove()
    try? FileManager.default.removeItem(at: harness.filesDirectory)
    try? FileManager.default.removeItem(
      at: URL.applicationSupportDirectory.appending(path: "BarSpeed/\(owner)"))
  }
  let record = try await barSpeedReading(student: owner, draft: UUID())
  let submission = VideoSubmission(studentID: owner, target: nil, speedSet: record.set)
  let selection = VideoTrimSelection(sourceDurationSeconds: 1, maxDurationSeconds: 120)
  let source = try RecorderVideoTrimFiles.makeWorkingCopy(of: fixture.sourceURL)
  let preview = try await PassthroughVideoTrimExporter().export(
    sourceURL: source, selection: selection)
  defer { try? FileManager.default.removeItem(at: preview) }
  let badge = VideoBadgeInfo(exerciseName: "Bench", weightKg: 80)
  let album = try BarSpeedAlbumExport.start(source: preview, badge: badge) { output in
    FileManager.default.fileExists(atPath: output.path)
  }
  // Simulate closing on the same main-actor turn, before export can read its input.
  try FileManager.default.removeItem(at: preview)
  var trimmed: URL?
  let session = VideoTrimSession(
    sourceURL: source, maxDurationSeconds: 120, submission: submission,
    onSave: { trimmed = $0 }, onCancel: {}, onFailure: { Issue.record("Upload trim failed") })
  await session.exportTrim(selection: selection, measurement: record)
  let upload = try #require(trimmed)
  #expect(upload != preview)
  let model = VideoAttachmentViewModel(manager: harness.manager)
  await model.attach(
    sourceURL: upload, draftID: record.set.setID, studentID: owner, trainingDate: .now,
    speed: submission, resolveSetLogID: { UUID() })
  let video = try #require(await harness.manager.attachments(studentID: owner).first)
  defer { BarSpeedSet.remember(nil, for: video) }
  await harness.manager.activeUploads[video.id]?.value
  #expect(try await harness.repository.fetch(id: video.id)?.status == .uploaded)
  #expect(try await album.value)
}

@MainActor @Test(.enabled(if: BarSpeedAccess.enabled))
func barSpeedOfflineHistoryPlaysDeliveredLocalMovie() async throws {
  let harness = VideoUploadHarness()
  let owner = UUID()
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  let measurement = try await barSpeedReading(student: owner, draft: UUID())
  let submission = VideoSubmission(studentID: owner, target: nil, speedSet: measurement.set)
  let model = VideoAttachmentViewModel(manager: harness.manager)
  let canonical = UUID()
  await model.attach(
    sourceURL: harness.sourceURL, draftID: measurement.set.setID, studentID: owner,
    trainingDate: .now, speed: submission, resolveSetLogID: { canonical })
  let video = try #require(await harness.manager.attachments(studentID: owner).first)
  defer { BarSpeedSet.remember(nil, for: video) }
  await harness.manager.activeUploads[video.id]?.value
  await harness.manager.cleanRetainedVideos(studentID: owner)
  // No replay repository, and the upload rendition has already been removed.
  let history = CompletedVideoReplayModel(
    services: .init(manager: harness.manager), feedback: nil)
  await history.load(studentID: owner)
  let selected = try #require(history.historyVideo(setLogID: canonical))
  let source = try await history.source(for: selected)
  #expect(source.url.isFileURL)
  #expect(try Data(contentsOf: source.url) == Data([1]))
  let replay = try #require(await history.speedReplay(for: selected))
  let original = try #require(replay.source?.original)
  #expect(original.standardizedFileURL.path == source.url.standardizedFileURL.path)
}

@MainActor @Test(.enabled(if: BarSpeedAccess.enabled))
func barSpeedFailedResultWriteStillOffersSameDayMeasurement() async throws {
  let harness = VideoUploadHarness()
  let owner = UUID()
  let folder = URL.applicationSupportDirectory.appending(path: "BarSpeed/\(owner)")
  defer {
    try? FileManager.default.removeItem(at: harness.filesDirectory)
    try? FileManager.default.removeItem(at: folder)
  }
  let measurement = try await barSpeedReading(student: owner, draft: UUID())
  let submission = VideoSubmission(studentID: owner, target: nil, speedSet: measurement.set)
  submission.speedRecord = measurement
  let model = VideoAttachmentViewModel(manager: harness.manager)
  try FileManager.default.createDirectory(
    at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
  try Data().write(to: folder)
  let canonical = UUID()
  await model.attach(
    sourceURL: harness.sourceURL, draftID: measurement.set.setID, studentID: owner,
    trainingDate: .now, speed: submission,
    resolveSetLogID: { canonical })
  #if MEETPR_VBT
    await harness.manager.speedWork?.value
  #endif
  try FileManager.default.removeItem(at: folder)
  #expect(model.speedSaveFailed)
  #expect(model.lastErrorMessage == nil)
  let video = try #require(await harness.manager.attachments(studentID: owner).first)
  defer { BarSpeedSet.remember(nil, for: video) }
  await harness.manager.activeUploads[video.id]?.value
  let delivered = try #require(try await harness.repository.fetch(id: video.id))
  #expect(delivered.status == .uploaded)
  let replay = try #require(await harness.manager.barSpeedReplay(delivered))
  #expect(replay.record == nil)
  let retry = try #require(replay.source)
  #expect(retry.set.setID == canonical)
  #expect(FileManager.default.fileExists(atPath: retry.original.path))
  try await replay.save(measurement)
  let remote = try #require(delivered.remoteAttachmentID)
  #expect(await BarSpeedStore.shared.load(student: owner, video: remote)?.set.setID == canonical)
}

@MainActor @Test(.enabled(if: BarSpeedAccess.enabled))
func barSpeedMeasuredMovieSurvivesLostPendingMarker() async throws {
  let harness = VideoUploadHarness()
  let owner = UUID()
  defer {
    try? FileManager.default.removeItem(at: harness.filesDirectory)
    try? FileManager.default.removeItem(
      at: URL.applicationSupportDirectory.appending(path: "BarSpeed/\(owner)"))
  }
  let draft = UUID()
  let measurement = try await barSpeedReading(student: owner, draft: draft)
  let pending = try await harness.manager.retainForSet(
    sourceURL: harness.sourceURL, draftID: draft, studentID: owner, trainingDate: .now)
  try await BarSpeedStore.shared.save(measurement, video: pending.id)
  #expect(BarSpeedSet.pending(for: pending) == nil)
  _ = try await harness.manager.bindPending(recordID: pending.id, setLogID: UUID())
  await harness.manager.activeUploads[pending.id]?.value
  let delivered = try #require(try await harness.repository.fetch(id: pending.id))
  #expect(delivered.status == .uploaded)
  let original = try #require(await harness.manager.retainedSourceURL(recordID: pending.id))
  #expect(delivered.localFileName == original.lastPathComponent)
}

@Test func barSpeedRetakeRetriesOneFailedInvalidation() async throws {
  let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let store = BarSpeedStore(root: root)
  let first = try await barSpeedReading(student: UUID(), draft: UUID())
  let video = UUID()
  try await store.save(first, video: video)
  let attempts = RecoveryLockedCounter()
  await store.invalidate(student: first.set.studentID, video: video) { url in
    attempts.increment()
    guard attempts.value > 1 else { throw CocoaError(.fileWriteUnknown) }
    try FileManager.default.removeItem(at: url)
  }
  #expect(attempts.value == 2)
  #expect(await BarSpeedStore(root: root).load(student: first.set.studentID, video: video) == nil)
}

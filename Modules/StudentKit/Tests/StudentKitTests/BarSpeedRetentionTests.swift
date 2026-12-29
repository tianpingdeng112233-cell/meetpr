import CoreModels
import Foundation
import Testing

@testable import StudentKit

@Test(.enabled(if: BarSpeedAccess.enabled))
func barSpeedDeliveredOriginalSurvivesRestartCleanup() async throws {
  let harness = VideoUploadHarness()
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  try FileManager.default.createDirectory(
    at: harness.filesDirectory, withIntermediateDirectories: true)
  let id = UUID()
  let student = UUID()
  let original = await harness.manager.sourceFileURL(recordID: id, pathExtension: "mov")
  let rendition = await harness.manager.exportedFileURL(recordID: id)
  try Data([1]).write(to: original)
  try Data([2]).write(to: rendition)
  let now = await harness.manager.now()
  // No pending marker in UserDefaults: the record alone has to protect the file.
  try await harness.repository.save(
    VideoAttachment(
      id: id, setLogID: UUID(), studentID: student, remoteAttachmentID: UUID(),
      status: .uploaded, contentType: "video/mp4", durationSeconds: 22, sizeBytes: 1,
      localFileName: original.lastPathComponent, recordedAt: now, trainingDate: now,
      uploadedAt: now))
  await harness.manager.cleanRetainedVideos(studentID: student)
  #expect(FileManager.default.fileExists(atPath: original.path))
  #expect(!FileManager.default.fileExists(atPath: rendition.path))
  #expect(
    try await harness.manager.playbackSource(attachmentID: id)?.url.lastPathComponent
      == original.lastPathComponent)
}

@MainActor @Test func barSpeedFailedTrimDropsMeasurement() async throws {
  struct Failing: VideoTrimExporting {
    func export(sourceURL: URL, selection: VideoTrimSelection) async throws -> URL {
      throw CocoaError(.fileWriteUnknown)
    }
  }
  let output = try await SampleBarSpeedEngine(step: .zero).analyze(barSpeedSample) { _ in }
  let record = BarSpeedRecord(
    set: .init(
      studentID: UUID(), setID: UUID(), exerciseID: UUID(), family: .squat, weight: 100,
      reps: 5, order: 1),
    request: barSpeedSample, result: output)
  let submission = VideoSubmission(studentID: UUID(), target: nil)
  let session = VideoTrimSession(
    sourceURL: URL.temporaryDirectory.appending(path: UUID().uuidString),
    maxDurationSeconds: 120, submission: submission, onSave: { _ in }, onCancel: {}, onFailure: {})
  await session.exportTrim(
    selection: .init(sourceDurationSeconds: 1, maxDurationSeconds: 120), measurement: record,
    using: Failing())
  #expect(submission.speedRecord == nil)
}

@MainActor @Test(.enabled(if: BarSpeedAccess.enabled), arguments: [true, false])
func barSpeedDeliveryKeepsOnlyOriginal(measured: Bool) async throws {
  let harness = VideoUploadHarness()
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  let owner = UUID()
  let draft = UUID()
  let set = BarSpeedSet(
    studentID: owner, setID: draft, exerciseID: UUID(), family: .bench,
    weight: 80, reps: 5, order: 1)
  let submission = VideoSubmission(studentID: owner, target: nil, speedSet: set)
  if measured {
    let output = try await SampleBarSpeedEngine(step: .zero).analyze(barSpeedSample) { _ in }
    submission.speedRecord = .init(set: set, request: barSpeedSample, result: output)
  }
  defer {
    try? FileManager.default.removeItem(
      at: URL.applicationSupportDirectory.appending(path: "BarSpeed/\(owner.uuidString)"))
  }
  let model = VideoAttachmentViewModel(manager: harness.manager)
  await model.attach(
    sourceURL: harness.sourceURL, draftID: draft, studentID: owner, trainingDate: .now,
    speed: submission, resolveSetLogID: { UUID() })
  let id = try #require(await harness.manager.attachments(studentID: owner).first?.id)
  let delivered = try await waitForStatus(harness.repository, id: id, oneOf: [.uploaded])
  defer { BarSpeedSet.remember(nil, for: delivered) }
  let original = try #require(await harness.manager.retainedSourceURL(recordID: id))
  #expect(delivered.localFileName == original.lastPathComponent)
  await harness.manager.activeUploads[id]?.value
  #if MEETPR_VBT
    await harness.manager.speedWork?.value
  #endif
  let rendition = await harness.manager.exportedFileURL(recordID: id)
  #expect(FileManager.default.fileExists(atPath: original.path))
  #expect(!FileManager.default.fileExists(atPath: rendition.path))
  let remote = try #require(delivered.remoteAttachmentID)
  #expect(await (BarSpeedStore.shared.load(student: owner, video: remote) != nil) == measured)
}

@Test(.enabled(if: !BarSpeedAccess.enabled))
func barSpeedDisabledDeliveryIgnoresMeasurementMetadata() async throws {
  let harness = VideoUploadHarness()
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  let owner = UUID()
  let draft = UUID()
  let pending = try await harness.manager.retainForSet(
    sourceURL: harness.sourceURL, draftID: draft, studentID: owner, trainingDate: .now)
  let marker = BarSpeedSet(
    studentID: owner, setID: draft, exerciseID: UUID(), family: .bench, weight: 80,
    reps: 5, order: 1)
  BarSpeedSet.remember(marker, for: pending)
  defer { BarSpeedSet.remember(nil, for: pending) }
  _ = try await harness.manager.bindPending(recordID: pending.id, setLogID: UUID())
  await harness.manager.activeUploads[pending.id]?.value
  let delivered = try #require(try await harness.repository.fetch(id: pending.id))
  #expect(delivered.status == .uploaded)
  #expect(delivered.localFileName == "\(pending.id).mp4")
  #expect(await harness.manager.retainedSourceURL(recordID: pending.id) == nil)
  #expect(await harness.manager.barSpeedReplay(delivered) == nil)
  await harness.manager.cleanRetainedVideos(studentID: owner)
  #expect(BarSpeedSet.pending(for: delivered) == marker)
}

@Test(.enabled(if: BarSpeedAccess.enabled))
func barSpeedMixedCapacityDropsMeasuredFirst() async throws {
  try await checkSpeedCapacity(pendingMB: 0, kept: [0, 1, 2])
}

@Test(.enabled(if: BarSpeedAccess.enabled))
func barSpeedCapacityProtectsPendingAndNewestOriginal() async throws {
  try await checkSpeedCapacity(pendingMB: 270, kept: [0, 2, 4])
}

@Test(.enabled(if: !BarSpeedAccess.enabled))
func barSpeedDisabledCapacityUsesOldestDelivery() async throws {
  try await checkSpeedCapacity(pendingMB: 0, kept: [1, 2, 3])
}

private func checkSpeedCapacity(pendingMB: Int, kept: Set<Int>) async throws {
  let harness = VideoUploadHarness()
  let student = UUID()
  let day = Calendar.current.startOfDay(for: .now)
  var urls: [URL] = []
  defer {
    try? FileManager.default.removeItem(at: harness.filesDirectory)
    try? FileManager.default.removeItem(
      at: URL.applicationSupportDirectory.appending(path: "BarSpeed/\(student)"))
  }
  let sizes = [40, 100, 100, 280] + (pendingMB > 0 ? [pendingMB] : [])
  for (index, size) in sizes.enumerated() {
    let id = UUID()
    let set = UUID()
    let name = index == 0 || !BarSpeedAccess.enabled ? "\(id).mp4" : "\(id).source.mov"
    let url = harness.filesDirectory.appending(path: name)
    urls.append(url)
    try Data().write(to: url)
    let file = try FileHandle(forWritingTo: url)
    try file.truncate(atOffset: UInt64(size) * 1_024 * 1_024)
    try file.close()
    let video = VideoAttachment(
      id: id, setLogID: set, studentID: student, remoteAttachmentID: UUID(),
      status: index == 4 ? .pending : .uploaded, contentType: "video/mp4",
      durationSeconds: 5, sizeBytes: 1, localFileName: index == 4 ? nil : name,
      recordedAt: day.addingTimeInterval(Double(index)), trainingDate: day)
    try await harness.repository.save(video)
    if index >= 3 {
      let reading = try await barSpeedReading(student: student, draft: set)
      try await BarSpeedStore.shared.save(reading, video: id)
    }
  }
  await harness.manager.cleanRetainedVideos(studentID: student)
  for (index, url) in urls.enumerated() {
    #expect(FileManager.default.fileExists(atPath: url.path) == kept.contains(index))
  }
}

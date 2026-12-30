import CoreModels
import Foundation
import Networking
import RepositoryContracts
import Testing

@testable import Analytics
@testable import StudentKit

@Test(arguments: [TrimMeasurement.Source.camera, .album])
func deliveryConfirmWhenTrimFails(source: TrimMeasurement.Source) throws {
  let events = EventSample()
  let submission = VideoSubmission(
    studentID: UUID(), target: nil, observer: { _ in (UUID(), events.recorder) })
  let session = VideoTrimSession(
    sourceURL: URL.temporaryDirectory.appending(path: UUID().uuidString),
    maxDurationSeconds: 120, source: source, recorder: nil, submission: submission,
    onSave: { _ in }, onCancel: {}, onFailure: {})
  session.confirmUpload()
  #expect(events.props("delivery").map { $0["stage"] } == [.enumCase("confirm")])
  session.confirmUpload()
  session.failed()

  let recorded = events.props("delivery")
  #expect(recorded.map { $0["stage"] } == [.enumCase("confirm"), .enumCase("failed")])
  let confirm = try #require(recorded.first)
  #expect(confirm["source"] == .enumCase(source.rawValue))
  #expect(confirm["fps"] == .enumCase("unknown"))
  #expect(AnalyticsEvent.studentAction.propertyKeys.isSuperset(of: confirm.keys))
  #expect(recorded.last?["send_id"] == confirm["send_id"])
  #expect(recorded.last?["source"] == nil)
  #expect(recorded.last?["fps"] == nil)
}

@Test func deliveryConfirmRespectsConsentAndGlobalProperties() throws {
  let events = EventSample()
  let denied = VideoSubmission(studentID: UUID(), target: nil, observer: { _ in nil })
  denied.confirm()
  #expect(denied.consume() == nil)

  let target = VideoSubmission.Target(
    setID: UUID(), planExerciseID: UUID(), planDayID: UUID(), exerciseID: UUID(),
    index: 2, logID: UUID())
  let submission = VideoSubmission(
    studentID: UUID(), target: target, buildTrack: .global,
    observer: { _ in (UUID(), events.recorder) })
  submission.confirm(source: .album)
  let receipt = try #require(submission.consume())
  let expected: StudentProperties = [
    "action": .enumCase("delivery"), "stage": .enumCase("confirm"), "send_id": .id(receipt.id),
    "offset_min": .int(TimeZone.current.secondsFromGMT() / 60), "set_index": .int(2),
    "set_id": .id(try #require(target.setID)),
    "plan_exercise_id": .id(try #require(target.planExerciseID)),
    "plan_day_id": .id(try #require(target.planDayID)),
    "exercise_id": .id(try #require(target.exerciseID)),
    "set_log_id": .id(try #require(target.logID)),
  ]
  #expect(events.props("delivery") == [expected])
}

@Test func deliveryConfirmDirectUploadDoesNotRepeatOnRetry() async throws {
  let harness = VideoUploadHarness()
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  let events = EventSample()
  let owner = UUID()
  await harness.manager.observeDeliveries { _ in (owner, events.recorder) }
  await harness.service.setPartFailures([1: 1])
  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  let uploaded = try await waitForStatus(harness.repository, id: record.id, oneOf: [.uploaded])
  try await waitUntil { events.props("delivery").count >= 2 }
  let signals = events.props("delivery")
  #expect(signals.map { $0["stage"] } == [.enumCase("confirm"), .enumCase("linked")])
  #expect(signals.first?["fps"] == .enumCase("unknown"))
  #expect(signals.first?["source"] == .enumCase("album"))
  #expect(signals.first?["send_id"] == signals.last?["send_id"])
  #expect(await harness.service.partAttempts[1] == 2)
  for stage in ["retry", "failed", "removed"] {
    await harness.manager.delivery(stage, uploaded)
  }
  let rest = events.props("delivery").dropFirst()
  #expect(rest.count == 4)
  #expect(rest.allSatisfy { $0["fps"] == nil && $0["source"] == nil })
}

@Test func deliveryConfirmManagerGlobalKeepsOriginalFields() async throws {
  let harness = VideoUploadHarness()
  defer {
    try? FileManager.default.removeItem(at: harness.filesDirectory)
    try? FileManager.default.removeItem(at: harness.sourceURL)
  }
  let events = EventSample()
  let owner = UUID()
  let log = UUID()
  let record = UUID()
  await harness.manager.observeDeliveries(buildTrack: .global) { _ in (owner, events.recorder) }
  await harness.manager.confirmedVideo(record, student: UUID(), log: log)
  let confirm = try #require(events.props("delivery").first)
  let send = try #require(confirm["send_id"])
  let expected: StudentProperties = [
    "action": .enumCase("delivery"), "stage": .enumCase("confirm"), "send_id": send,
    "offset_min": .int(TimeZone.current.secondsFromGMT() / 60), "set_log_id": .id(log),
  ]
  #expect(events.props("delivery") == [expected])
}

@Test func deliveryConfirmReachesAnalyticsWithoutHandoff() async throws {
  let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let queue = EventQueueStore(directory: directory)
  let core = AnalyticsCore(
    queue: queue, installCrashCapture: { _, _ in nil })
  let analytics = Analytics(directory: directory, makeCore: { core })
  let student = UUID()
  analytics.configure(
    baseURL: try #require(URL(string: "https://example.invalid")),
    transport: { _, _ in throw URLError(.notConnectedToInternet) },
    accessTokenProvider: { nil }, privacyNoticeConfirmed: true, account: student)
  defer { analytics.stopCollection() }
  let submission = VideoSubmission(
    studentID: student, target: nil, observer: { analytics.deliveryRecorder(for: $0) })
  submission.confirm()
  try await waitUntil { await queue.count() == 1 }
  let events = await queue.events()
  let confirm = try #require(events.first { $0.props["stage"] == .enumCase("confirm") })
  #expect(confirm.props["fps"] == .enumCase("unknown"))
  #expect(confirm.props["source"] == .enumCase("camera"))
}

@Test func deliveryConfirmDirectUploadPrecedesDurationValidation() async throws {
  let harness = VideoUploadHarness(exporter: MockVideoExporter(duration: 200))
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  let events = EventSample()
  let owner = UUID()
  await harness.manager.observeDeliveries { _ in (owner, events.recorder) }
  await #expect(throws: VideoUploadError.self) {
    try await harness.manager.enqueue(
      sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  }
  let direct = try #require(events.props("delivery").last)
  #expect(direct["stage"] == .enumCase("confirm"))
  #expect(direct["source"] == .enumCase("album"))
  #expect(direct["fps"] == .enumCase("unknown"))
  #expect(events.props("delivery").count == 1)
}

@Test func deliveryConfirmUnreadablePreviewFallsBackToUnknown() async throws {
  let events = EventSample()
  let submission = VideoSubmission(
    studentID: UUID(), target: nil, observer: { _ in (UUID(), events.recorder) })
  let url = try makeTemporaryVideoSource()
  defer { try? FileManager.default.removeItem(at: url) }
  await submission.preloadFrameRate(from: url)
  submission.confirm(sourceURL: url)
  let signal = try #require(events.props("delivery").first)
  #expect(signal["fps"] == .enumCase("unknown"))
}

private func missingVideo() -> VideoAttachment {
  VideoAttachment(
    id: UUID(), setLogID: UUID(), studentID: UUID(), status: .failed,
    contentType: "video/mp4", durationSeconds: 5, sizeBytes: 100, recordedAt: .now)
}

@Test(arguments: [MeetPRBuildTrack.global, .china])
func deliveryConfirmReplacementFollowsReplaced(track: MeetPRBuildTrack) async throws {
  let harness = VideoUploadHarness()
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  let events = EventSample()
  let owner = UUID()
  let record = missingVideo()
  try await harness.repository.save(record)
  await harness.manager.observeDeliveries(buildTrack: track) { _ in (owner, events.recorder) }
  await harness.manager.confirmedVideo(record.id, student: record.studentID, log: record.setLogID)
  let model = await VideoAttachmentViewModel(manager: harness.manager)
  try #require(await model.restoreMissingVideo(record, sourceURL: harness.sourceURL))
  try await waitUntil { events.props("delivery").contains { $0["stage"] == .enumCase("linked") } }
  let signals = events.props("delivery")
  try #require(
    signals.map { $0["stage"] } == [
      .enumCase("confirm"), .enumCase("replaced"), .enumCase("confirm"), .enumCase("linked"),
    ])
  let previous = try #require(signals[0]["send_id"])
  let current = try #require(signals[2]["send_id"])
  #expect(previous != current)
  #expect(signals[3]["send_id"] == current)
  let offset = AnalyticsValue.int(TimeZone.current.secondsFromGMT() / 60)
  let replaced: StudentProperties = [
    "action": .enumCase("delivery"), "stage": .enumCase("replaced"), "send_id": previous,
    "offset_min": offset, "set_log_id": .id(record.setLogID),
  ]
  var confirm: StudentProperties = [
    "action": .enumCase("delivery"), "stage": .enumCase("confirm"), "send_id": current,
    "offset_min": offset, "set_log_id": .id(record.setLogID),
  ]
  if track == .china {
    confirm["source"] = .enumCase("album")
    confirm["fps"] = .enumCase("unknown")
  }
  #expect(signals[1] == replaced)
  #expect(signals[2] == confirm)
  #expect(signals[3]["fps"] == nil && signals[3]["source"] == nil)
}

@Test func deliveryConfirmReplacementRejectsExcessDuration() async throws {
  let harness = VideoUploadHarness(exporter: MockVideoExporter(duration: 200))
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  let events = EventSample()
  let owner = UUID()
  let record = missingVideo()
  try await harness.repository.save(record)
  await harness.manager.observeDeliveries(buildTrack: .global) { _ in (owner, events.recorder) }
  await #expect(throws: VideoUploadError.durationExceedsLimit(seconds: 200, maxSeconds: 120)) {
    try await harness.manager.replaceMissingSource(
      attachmentID: record.id, sourceURL: harness.sourceURL)
  }
  #expect(events.props("delivery").isEmpty)
}

@Test func deliveryConfirmReplacementDoesNotRecordCopyFailure() async throws {
  let harness = VideoUploadHarness()
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  let events = EventSample()
  let owner = UUID()
  let record = missingVideo()
  try await harness.repository.save(record)
  await harness.manager.observeDeliveries(buildTrack: .global) { _ in (owner, events.recorder) }
  try FileManager.default.removeItem(at: harness.sourceURL)
  // MockVideoExporter supplies a valid duration even when the picker file has vanished.
  await #expect(throws: CocoaError.self) {
    try await harness.manager.replaceMissingSource(
      attachmentID: record.id, sourceURL: harness.sourceURL)
  }
  #expect(events.props("delivery").isEmpty)
}

@Test func deliveryConfirmReplacementDoesNotRecordSaveFailure() async throws {
  let harness = VideoUploadHarness()
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  let events = EventSample()
  let owner = UUID()
  let record = missingVideo()
  let manager = VideoUploadManager(
    service: harness.service, exporter: MockVideoExporter(),
    repository: UnwritableVideoStore(record: record), filesDirectory: harness.filesDirectory)
  await manager.observeDeliveries(buildTrack: .global) { _ in (owner, events.recorder) }
  await #expect(throws: UnwritableVideoStore.SaveError.self) {
    try await manager.replaceMissingSource(attachmentID: record.id, sourceURL: harness.sourceURL)
  }
  #expect(events.props("delivery").isEmpty)
}

@Test @MainActor func deliveryConfirmReplacementUsesStoredPendingSlot() async throws {
  let harness = VideoUploadHarness()
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  let events = EventSample()
  let owner = UUID()
  let selected = missingVideo()
  var stored = selected
  let exercise = UUID()
  stored.pendingDraftID = UUID()
  stored.pendingSetSlot = .init(planExerciseID: exercise, setIndex: 3)
  try await harness.repository.save(stored)
  await harness.manager.observeDeliveries(buildTrack: .global) { _ in (owner, events.recorder) }
  let model = VideoAttachmentViewModel(manager: harness.manager)
  try #require(await model.restoreMissingVideo(selected, sourceURL: harness.sourceURL))

  // Without a previous receipt there is no replaced event or server log ID.
  let signals = events.props("delivery")
  let send = try #require(signals.first?["send_id"])
  let expected: StudentProperties = [
    "action": .enumCase("delivery"), "stage": .enumCase("confirm"), "send_id": send,
    "offset_min": .int(TimeZone.current.secondsFromGMT() / 60),
    "plan_exercise_id": .id(exercise), "set_index": .int(3),
  ]
  #expect(signals == [expected])
}

private struct UnwritableVideoStore: VideoAttachmentRepository {
  struct SaveError: Error {}
  let record: VideoAttachment

  func save(_ attachment: VideoAttachment) throws { throw SaveError() }
  func fetch(id: UUID) -> VideoAttachment? { record.id == id ? record : nil }
  func fetch(setLogID: UUID) -> [VideoAttachment] { record.setLogID == setLogID ? [record] : [] }
  func fetchAll(studentID: UUID) -> [VideoAttachment] {
    record.studentID == studentID ? [record] : []
  }
  func delete(id: UUID) throws { throw SaveError() }
  func playbackURL(for attachment: VideoAttachment) -> URL? { nil }
  func persistUploadedPart(
    _ part: VideoUploadedPart, recordID: UUID, expectedUploadGeneration: Int
  ) throws -> VideoAttachment? {
    throw SaveError()
  }
}

@Test func deliveryConfirmKeepsNewestPreviewWhenOlderReadFinishesLast() async throws {
  let events = EventSample()
  let submission = VideoSubmission(
    studentID: UUID(), target: nil, buildTrack: .china,
    observer: { _ in (UUID(), events.recorder) })
  let older = URL.temporaryDirectory.appending(path: "older.mov")
  let newer = URL.temporaryDirectory.appending(path: "newer.mov")
  let (started, signal) = AsyncStream<Void>.makeStream()
  let (resume, release) = AsyncStream<Void>.makeStream()
  let pending = Task {
    await submission.preloadFrameRate(from: older) { _ in
      signal.finish()
      for await _ in resume {}
      return .thirty
    }
  }
  for await _ in started {}
  await submission.preloadFrameRate(from: newer) { _ in .sixty }
  release.finish()
  await pending.value

  submission.confirm(source: .album, sourceURL: newer)
  let confirm = try #require(events.props("delivery").first)
  #expect(confirm["fps"] == .enumCase("60"))
}

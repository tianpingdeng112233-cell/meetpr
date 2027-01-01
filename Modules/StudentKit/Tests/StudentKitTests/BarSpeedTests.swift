import AVFoundation
import ChatUI
import CoreModels
import Foundation
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@Test func barSpeedEntry() {
  for family in [LiftFamily.squat, .bench, .deadlift] {
    #expect(BarSpeedAccess.allowsEditor(enabled: true, family: family, accessory: false))
    #expect(!BarSpeedAccess.allowsEditor(enabled: false, family: family, accessory: false))
    #expect(!BarSpeedAccess.allowsEditor(enabled: true, family: family, accessory: true))
  }
  #expect(!BarSpeedAccess.allowsEditor(enabled: true, family: nil, accessory: false))
}

let barSpeedSample = BarSpeedRequest(
  original: URL(fileURLWithPath: "/sample.mov"), trim: 2.5...24.1,
  circle: .init(time: 3, x: 0.38, y: 0.326, radius: 0.153),
  diameterMeters: 0.45, expectedReps: 5, family: .squat)

@MainActor
@Test func barSpeedAnalysis() async throws {
  for scenario in SampleBarSpeedEngine.Scenario.allCases {
    let model = BarSpeedAnalysis(engine: SampleBarSpeedEngine(scenario: scenario, step: .zero))
    await model.analyze(barSpeedSample)
    switch scenario {
    case .failure: #expect(model.phase == .failure)
    case .cancelled: #expect(model.phase == .selecting)
    default:
      #expect(model.phase == .replay)
      let result = try #require(model.result)
      #expect(result.reps.count == 5)
      #expect(result.reps.first?.mean == 0.608)
      #expect(result.reps.filter { !$0.doubts.isEmpty }.count == (scenario == .partial ? 2 : 0))
      #expect(result.doubts == (scenario == .compressed ? [.compressed] : []))
      #expect(result.frames.first?.time == 0.5)
      #expect(model.progress == 1)
    }
  }
  let model = BarSpeedAnalysis(engine: SampleBarSpeedEngine())
  let task = Task { await model.analyze(barSpeedSample) }
  await Task.yield()
  task.cancel()
  await task.value
  #expect(model.phase == .selecting)
  #expect(model.result == nil)
}

@Test func barSpeedFill() {
  let result = BarSpeedResult(
    reps: [1.0, 5.0].map {
      .init(
        start: $0 - 1, bottom: $0, top: $0 + 1, end: $0 + 1.1, mean: 0.6,
        travelCM: 60, doubts: [])
    },
    frames: [
      .init(time: 1, x: 0, y: 0.75, valid: true, velocity: 0),
      .init(time: 1.5, x: 0, y: 0.625, valid: true, velocity: 1),
      .init(time: 2, x: 0, y: 0.25, valid: true, velocity: 0),
    ], doubts: [], engineVersion: "test", metricVersion: "1")
  #expect(result.fill(at: 0.8) == 0)
  #expect(result.fill(at: 1.5) == 0.25)
  #expect(result.fill(at: 2) == 1)
  #expect(result.fill(at: 3.3) == 1)
  #expect(abs(result.fill(at: 3.45) - 0.5) < 0.001)
  #expect(result.fill(at: 3.6) == 0)
  #expect(result.fill(at: 5) == 0)
  #expect(result.fill(at: 10) == 1)
}

@Test func barSpeedStorage() async throws {
  let owner = UUID()
  let root = await BarSpeedStore.shared.root
  defer { try? FileManager.default.removeItem(at: root.appending(path: owner.uuidString)) }
  let store = BarSpeedStore.shared
  let context = BarSpeedSet(
    studentID: owner, setID: UUID(), exerciseID: UUID(), family: .squat,
    weight: 135, reps: 5, order: 2)
  let engine = SampleBarSpeedEngine(step: .zero)
  let output = try await engine.analyze(barSpeedSample) { _ in }
  let record = BarSpeedRecord(set: context, request: barSpeedSample, result: output)
  let video = UUID()
  try await store.save(record, video: video)
  let harness = VideoUploadHarness()
  defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
  let remote = UUID()
  try await store.link(student: owner, video: video, remote: remote)
  let yesterday = Date.now.addingTimeInterval(-86_400)
  let attachment = VideoAttachment(
    id: video, setLogID: context.setID, studentID: owner, remoteAttachmentID: remote,
    status: .uploaded, contentType: "video/mp4", durationSeconds: 22, sizeBytes: 1,
    localFileName: "clip.mp4", recordedAt: yesterday, trainingDate: yesterday,
    uploadedAt: yesterday)
  try await harness.repository.save(attachment)
  let movie = await harness.manager.fileURL(for: attachment)
  try Data([1]).write(to: movie)
  await harness.manager.cleanRetainedVideos(studentID: owner)
  #expect(await harness.manager.retainedSourceURL(recordID: video) == nil)
  #expect(!FileManager.default.fileExists(atPath: movie.path))
  let reopened = BarSpeedStore(root: root)
  #expect(await reopened.load(student: owner, video: video) == record)
  #expect(await reopened.load(student: owner, video: remote) == record)
  #expect(await reopened.load(student: UUID(), video: video) == nil)
  #expect(await reopened.history(for: context) == [record])
  var other = context
  other.order = 1
  #expect(await reopened.history(for: other).isEmpty)
  other = context
  other.weight = 130
  #expect(await reopened.history(for: other).isEmpty)
  other = context
  other.exerciseID = UUID()
  #expect(await reopened.history(for: other).isEmpty)
  try await store.save(record, video: UUID())
  #expect(await reopened.load(student: owner, video: video) == nil)
  #expect(await reopened.history(for: context).count == 1)
}

@MainActor
@Test func barSpeedOriginalTime() async throws {
  let engine = SampleBarSpeedEngine(step: .zero)
  let model = BarSpeedAnalysis(engine: engine)
  let seed = try await engine.suggest(original: barSpeedSample.original)
  #expect(seed.time == 3)
  // The full take includes the margins outside the cropped reference clip.
  #expect(abs(seed.x - 0.4) < 0.01)
  #expect(abs(seed.y - 0.405) < 0.01)
  #expect(abs(seed.radius - 0.125) < 0.01)
  let request = BarSpeedRequest(
    original: barSpeedSample.original, trim: 0...28, circle: seed, diameterMeters: 0.45,
    expectedReps: 3, family: .squat)
  await model.analyze(request)
  let output = try #require(model.result)
  #expect(output.reps.count == 3)
  let first = try #require(output.frames.first)
  #expect(first.time == 3)
  #expect(abs(first.x - seed.x) < 0.01)
  #expect(abs(first.y - seed.y) < 0.01)
  #expect(output.reps.first?.bottom == 4.933)
}

@MainActor @Test func barSpeedBadgeShowsLastCompletedRep() async throws {
  let result = try await SampleBarSpeedEngine(step: .zero).analyze(barSpeedSample) { _ in }
  let badge = VideoBadgeInfo(exerciseName: "Squat", weightKg: 135, reps: 5, rpe: 7, setOrdinal: 2)
  func labels(at time: Double) throws -> [String] {
    let view = BarSpeedBadge(
      badge: badge, size: CGSize(width: 540, height: 960), result: result, time: time,
      expanded: .constant(true))
    return try view.inspect().findAll(ViewType.Text.self).map { try $0.string() }
  }
  let initial = try labels(at: result.reps[0].bottom)
  #expect(initial.contains("135 kg · RPE 7"))
  #expect(!initial.contains("0.61"))
  #expect(!initial.contains { $0.contains("×") })
  let first = try labels(at: result.reps[1].bottom)
  #expect(first.contains("0.61"))
  let second = try labels(at: result.reps[1].top)
  #expect(second.contains("0.64"))
  #expect(!second.contains("0.61"))
}

@MainActor @Test func barSpeedSaveLocksOnFirstTap() throws {
  var starts = 0
  var saving = false
  var saved = false
  let control = BarSpeedSaveControl(
    saved: Binding(get: { saved }, set: { saved = $0 }),
    saving: Binding(
      get: { saving },
      set: {
        saving = $0
        if $0 { starts += 1 }
      }))
  let idle = try control.inspect().find(ViewType.Button.self)
  try idle.tap()
  #expect(saving)
  try idle.tap()
  #expect(starts == 1)
  let busy = try control.inspect()
  #expect(try busy.find(ViewType.Button.self).isDisabled())
  #expect(busy.findAll(ViewType.ProgressView.self).count == 1)
  saving = false
  #expect(try !control.inspect().find(ViewType.Button.self).isDisabled())
  saved = true
  try idle.tap()
  #expect(starts == 1)
  #expect(try control.inspect().find(ViewType.Button.self).isDisabled())
}

@MainActor @Test func barSpeedPlaybackControls() throws {
  let badge = VideoBadgeInfo(exerciseName: "Squat", weightKg: 120, reps: 5, rpe: 8, setOrdinal: 2)
  #expect(
    badge.speedBadge == VideoBadgeInfo(exerciseName: "Squat", weightKg: 120, rpe: 8, setOrdinal: 2))
  for training in [true, false] {
    let player = SetEntryVideoPlayerView(
      playback: SetEntryVideoPlayer(), badge: badge, readOnly: !training,
      trainingReplay: training, retry: {})
    let view = try player.inspect()
    #expect(view.findAll(ViewType.Button.self).isEmpty == false)
    #expect((try? view.find(text: "1×")) == nil)
  }
  for feedback in [false, true] {
    let player = FeedbackVideoPlayerView(
      videoID: UUID(), url: barSpeedSample.original, markers: feedback ? [] : nil,
      badge: feedback ? badge : nil, refreshURL: { _ in barSpeedSample.original })
    _ = try player.inspect().find(button: "1x")
  }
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
    maxDurationSeconds: VideoUploadConfiguration.default.maxDurationSeconds, submission: submission,
    onSave: { _ in }, onCancel: {}, onFailure: {})
  await session.exportTrim(
    selection: .init(
      sourceDurationSeconds: 1,
      maxDurationSeconds: VideoUploadConfiguration.default.maxDurationSeconds), measurement: record,
    using: Failing())
  #expect(submission.speedRecord == nil)
}

@MainActor @Test(arguments: [true, false])
func barSpeedDeliveryUsesOrdinaryPlaybackMovie(measured: Bool) async throws {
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
  await harness.manager.activeUploads[id]?.value
  #if MEETPR_VBT
    await harness.manager.speedWork?.value
  #endif
  #expect(delivered.localFileName == "\(id).mp4")
  #expect(await harness.manager.retainedSourceURL(recordID: id) == nil)
  let playback = try await harness.manager.playbackSource(attachmentID: id)
  #expect(playback?.url.lastPathComponent == "\(id).mp4")
  let replay = await harness.manager.barSpeedReplay(delivered)
  #expect((replay != nil) == (measured && BarSpeedAccess.enabled))
  let remote = try #require(delivered.remoteAttachmentID)
  let linked = await BarSpeedStore.shared.load(student: owner, video: remote)
  #expect((linked != nil) == (measured && BarSpeedAccess.enabled))
}

import CoreModels
import DesignSystem
import Foundation
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

#if os(macOS)
  import AppKit
#endif

@MainActor
struct AllDayVideoReplayTests {
  @Test func emptyCameraKeepsItsFullHitTargetInTheSetRow() throws {
    let day = StudentAddedTestPlan.unsettledDemo().days[0]
    let draft = try #require(TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []).first)
    let row = AllDaySetRow(draft: draft, viewModel: nil, editable: true, onVideo: {})
    let camera = try row.inspect().find(AllDaySetVideoButton.self).actualView()
    let button = try camera.inspect().find(ViewType.Button.self)
    #expect(try button.buttonStyle() is PressScaleButtonStyle)
    let icon = try button.labelView().find(ViewType.Image.self)
    #expect(try icon.actualImage().name() == "video")
    _ = try icon.contentShape(Rectangle.self)
    let target = try #require(ImageRenderer(content: camera).cgImage)
    #expect(target.width == 56 && target.height == 52)
    let image = try #require(ImageRenderer(content: row.frame(width: 341)).cgImage)
    #expect(image.height >= 54)
  }

  #if os(macOS)
    @Test func readOnlyTransferRemainsVisibleButCannotBeTapped() throws {
      let day = StudentAddedTestPlan.unsettledDemo().days[0]
      var draft = try #require(TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []).first)
      let setID = UUID()
      draft.loggedSetID = setID
      let uploads = VideoAttachmentViewModel(manager: VideoUploadHarness().manager)
      let record = VideoAttachment(
        id: UUID(), setLogID: setID, studentID: StudentDemoSeed.studentID, status: .uploading,
        contentType: "video/mp4", durationSeconds: 2, sizeBytes: 100, recordedAt: .now)
      uploads.apply(.updated(record, progress: 0.5))
      let camera = AllDaySetVideoButton(
        draft: draft, trainingDate: day.scheduledDate, editable: false, uploads: uploads,
        replay: nil, onEditVideo: {})
      #expect(try camera.inspect().find(ViewType.Button.self).isDisabled())
      let bitmap = try NSBitmapImageRep(cgImage: #require(ImageRenderer(content: camera).cgImage))
      let inside = try #require(bitmap.colorAt(x: 28, y: 8))
      let outside = try #require(bitmap.colorAt(x: 28, y: 4))
      #expect(inside.alphaComponent == 1)
      #expect(outside.alphaComponent == 0)
    }
  #endif

  @Test func completedSetRowRetainsItsVideoControl() throws {
    let day = StudentAddedTestPlan.unsettledDemo().days[0]
    let draft = try #require(TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []).first)
    let row = AllDaySetRow(draft: draft, viewModel: nil, editable: false, onVideo: {})
    let video = try row.inspect().find(AllDaySetVideoButton.self).actualView()
    #expect(!video.editable)
    #expect(video.draft.id == draft.id)
  }

  @Test func completedExerciseKeepsDeliveredVideoAndOpensReadOnlyReplay() async throws {
    let day = StudentAddedTestPlan.unsettledDemo().days[0]
    var draft = try #require(TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []).first)
    draft.loggedSetID = UUID()
    draft.completed = true
    let video = StudentVideo(
      id: UUID(), setLogID: draft.loggedSetID, planExerciseID: nil,
      contentType: "video/mp4", sizeBytes: 100, filename: nil, createdAt: .now, loggedAt: nil)
    let harness = VideoUploadHarness()
    let replay = CompletedVideoReplayModel(
      services: VideoUploadServices(
        manager: harness.manager, replayRepository: ReplayRepository(videos: [video])),
      feedback: nil)
    await replay.load(studentID: StudentDemoSeed.studentID)
    var editingOpened = false
    let view = AllDaySetVideoButton(
      draft: draft, trainingDate: day.scheduledDate, editable: false, uploads: nil,
      replay: replay, onEditVideo: { editingOpened = true })
    let button = try view.inspect().find(
      viewWithAccessibilityIdentifier: "allDay.camera.\(draft.id)"
    ).button()
    #expect(
      try button.labelView().find(ViewType.Image.self).foregroundStyleShapeStyle(Color.self)
        == Color.MeetPR.success)
    #expect(try button.labelView().find(ViewType.Image.self).actualImage().name() == "video.fill")
    try button.tap()
    #expect(view.deliveredVideoRemoval?.videoID == video.id)
    #expect(replay.selected?.video == .remote(video.id))
    #expect(replay.selected?.duringTraining == false)
    #expect(!editingOpened)
    #expect(replay.selected?.badge.exerciseName == draft.displayExerciseName)
  }

  @Test func uploadingTurnsFromGrayToGreenAndSurvivesDayCompletion() async throws {
    let day = StudentAddedTestPlan.unsettledDemo().days[0]
    var draft = try #require(TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []).first)
    let setID = UUID()
    draft.loggedSetID = setID
    let harness = VideoUploadHarness()
    await harness.service.setPartDelay(.milliseconds(250))
    let uploads = VideoAttachmentViewModel(manager: harness.manager)
    let replay = CompletedVideoReplayModel(
      services: VideoUploadServices(manager: harness.manager), feedback: nil)
    await replay.load(studentID: StudentDemoSeed.studentID)
    await uploads.start(studentID: StudentDemoSeed.studentID)
    await uploads.attach(
      sourceURL: harness.sourceURL, setLogID: setID, studentID: StudentDemoSeed.studentID)
    try await waitUntilOnMain { uploads.rowStates[setID]?.attachment.status == .uploading }
    var editingOpened = false
    let editable = AllDaySetVideoButton(
      draft: draft, trainingDate: day.scheduledDate, editable: true, uploads: uploads,
      replay: replay, onEditVideo: { editingOpened = true })
    #expect(editable.deliveredVideoRemoval == nil)
    #expect(try color(of: editable) == Color.MeetPR.textMuted)
    try await waitUntilOnMain { uploads.rowStates[setID]?.attachment.status == .uploaded }
    #expect(try color(of: editable) == Color.MeetPR.success)
    try editable.inspect().find(ViewType.Button.self).tap()
    #expect(editingOpened)
    let completed = AllDaySetVideoButton(
      draft: draft, trainingDate: day.scheduledDate, editable: false, uploads: uploads,
      replay: replay, onEditVideo: { Issue.record("Completed video opened the editor") })
    #expect(try color(of: completed) == Color.MeetPR.success)
    try completed.inspect().find(ViewType.Button.self).tap()
    let attachment = try #require(uploads.rowStates[setID]?.attachment)
    #expect(editable.deliveredVideoRemoval?.videoID == attachment.remoteAttachmentID)
    #expect(replay.selected?.video == .local(attachment.id))
    let source = try await replay.source(for: .local(attachment.id))
    if case .local(let url) = source {
      #expect(FileManager.default.fileExists(atPath: url.path))
    } else {
      Issue.record("Expected the retained local video to remain playable")
    }
  }

  @Test func cameraReportsPartialFillBeforeDelivery() throws {
    let day = StudentAddedTestPlan.unsettledDemo().days[0]
    var draft = try #require(TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []).first)
    let setID = UUID()
    draft.loggedSetID = setID
    let uploads = VideoAttachmentViewModel(manager: VideoUploadHarness().manager)
    let record = VideoAttachment(
      id: UUID(), setLogID: setID, studentID: StudentDemoSeed.studentID, status: .uploading,
      contentType: "video/mp4", durationSeconds: 2, sizeBytes: 100, recordedAt: .now)
    let view = AllDaySetVideoButton(
      draft: draft, trainingDate: day.scheduledDate, editable: true, uploads: uploads,
      replay: nil, onEditVideo: {})
    for fraction in [0.25, 0.5, 1] {
      uploads.apply(.updated(record, progress: fraction))
      let button = try view.inspect().find(ViewType.Button.self)
      #expect(try button.accessibilityValue().string() == fraction.formatted(.percent))
      #expect(try color(of: view) == Color.MeetPR.textMuted)
    }
  }

  @Test func restoredCameraShowsConfirmedBytesBeforeLiveStateLoads() async throws {
    let day = StudentAddedTestPlan.unsettledDemo().days[0]
    var draft = try #require(TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []).first)
    let setID = UUID()
    draft.loggedSetID = setID
    let harness = VideoUploadHarness(configuration: .init(partSizeBytes: 100))
    let record = VideoAttachment(
      id: UUID(), setLogID: setID, studentID: StudentDemoSeed.studentID,
      remoteAttachmentID: UUID(), status: .uploading, contentType: "video/mp4",
      durationSeconds: 1, sizeBytes: 250, recordedAt: .now, uploadPartCount: 3,
      uploadedParts: [.init(partNumber: 3, etag: "tail")], uploadGeneration: 1)
    try await harness.repository.save(record)
    let replay = CompletedVideoReplayModel(
      services: VideoUploadServices(manager: harness.manager), feedback: nil)
    await replay.load(studentID: StudentDemoSeed.studentID)
    let uploads = VideoAttachmentViewModel(manager: harness.manager)
    let camera = AllDaySetVideoButton(
      draft: draft, trainingDate: day.scheduledDate, editable: true, uploads: uploads,
      replay: replay, onEditVideo: {})
    #expect(uploads.rowStates[setID] == nil)
    #expect(
      try camera.inspect().find(ViewType.Button.self).accessibilityValue().string()
        == 0.2.formatted(.percent))
    uploads.apply(.updated(record, progress: 0.44821487))
    #expect(
      try camera.inspect().find(ViewType.Button.self).accessibilityValue().string()
        == 0.45.formatted(.percent))
  }

  @Test func completedSetWithoutVideoDoesNotOfferRecording() throws {
    let day = StudentAddedTestPlan.unsettledDemo().days[0]
    let draft = try #require(TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []).first)
    let view = AllDaySetVideoButton(
      draft: draft, trainingDate: day.scheduledDate, editable: false, uploads: nil,
      replay: nil, onEditVideo: {})
    #expect(try view.inspect().findAll(ViewType.Button.self).isEmpty)
  }

  @Test func newerServerVideoPlaysInsteadOfOpeningAnOlderLocalAttachment() async throws {
    let day = StudentAddedTestPlan.unsettledDemo().days[0]
    var draft = try #require(TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []).first)
    let setID = UUID()
    draft.loggedSetID = setID
    let harness = VideoUploadHarness()
    try await harness.repository.save(
      VideoAttachment(
        id: UUID(), setLogID: setID, studentID: StudentDemoSeed.studentID,
        status: .failed, contentType: "video/mp4", durationSeconds: 5, sizeBytes: 100,
        recordedAt: Date(timeIntervalSince1970: 10)))
    let video = StudentVideo(
      id: UUID(), setLogID: setID, planExerciseID: nil, contentType: "video/mp4",
      sizeBytes: 100, filename: nil, createdAt: Date(timeIntervalSince1970: 20), loggedAt: nil)
    let replay = CompletedVideoReplayModel(
      services: VideoUploadServices(
        manager: harness.manager, replayRepository: ReplayRepository(videos: [video])),
      feedback: nil)
    await replay.load(studentID: StudentDemoSeed.studentID)
    let view = AllDaySetVideoButton(
      draft: draft, trainingDate: day.scheduledDate, editable: true, uploads: nil,
      replay: replay, onEditVideo: { Issue.record("Opened the obsolete local video") })
    #expect(try color(of: view) == Color.MeetPR.success)
    try view.inspect().find(ViewType.Button.self).tap()
    #expect(view.deliveredVideoRemoval?.videoID == video.id)
    #expect(replay.selected?.video == .remote(video.id))
    #expect(replay.selected?.duringTraining == true)
  }

  private func color(of view: AllDaySetVideoButton) throws -> Color {
    try view.inspect().find(ViewType.Image.self).foregroundStyleShapeStyle(Color.self)
  }

}

extension AllDayVideoReplayTests {
  @Test func editableCompletedDayUsesOriginalReplayOnlyForServerVideo() async throws {
    let student = StudentDemoSeed.studentID
    let day = StudentAddedTestPlan.unsettledDemo().days[0]
    var draft = try #require(TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []).first)
    let setID = UUID()
    draft.loggedSetID = setID
    let video = StudentVideo(
      id: UUID(), setLogID: setID, planExerciseID: nil, contentType: "video/mp4",
      sizeBytes: 100, filename: nil, createdAt: .now, loggedAt: nil)
    let harness = VideoUploadHarness()
    let replay = CompletedVideoReplayModel(
      services: VideoUploadServices(
        manager: harness.manager, replayRepository: ReplayRepository(videos: [video])),
      feedback: nil)
    await replay.load(studentID: student)
    var opened = false
    let uploads = VideoAttachmentViewModel(manager: harness.manager)
    let camera = AllDaySetVideoButton(
      draft: draft, trainingDate: day.scheduledDate, editable: true, dayCompleted: true,
      uploads: uploads, replay: replay, onEditVideo: { opened = true })
    try camera.inspect().find(ViewType.Button.self).tap()
    #expect(replay.selected?.duringTraining == false)
    #expect(!opened)
    uploads.apply(
      .updated(
        VideoAttachment(
          id: UUID(), setLogID: setID, studentID: student, remoteAttachmentID: video.id,
          status: .uploaded, contentType: "video/mp4", durationSeconds: 1,
          sizeBytes: 100, recordedAt: .now), progress: 1))
    try camera.inspect().find(ViewType.Button.self).tap()
    #expect(opened)
  }

  @Test func trainingServerReplayRefreshesAlbumURLAfterPermission() async throws {
    let replay = CompletedVideoReplayModel(
      services: VideoUploadServices(
        manager: VideoUploadHarness().manager, replayRepository: ReplayRepository(videos: [])),
      feedback: nil)
    let day = StudentAddedTestPlan.unsettledDemo().days[0]
    let draft = try #require(TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []).first)
    replay.open(.remote(UUID()), badge: draft.videoBadge, duringTraining: true)
    let request = try #require(replay.selected)
    let player = try CompletedVideoReplayView(model: replay, request: request).inspect()
      .find(SetEntryVideoPlayerView.self).actualView()
    let old = URL(filePath: "/old.mov")
    player.playback.load(attachmentID: request.id, source: .remote(old))
    defer { player.playback.stop() }
    let resolve = player.albumSource(attachmentID: request.id, original: old)
    #expect(try await resolve() == URL(filePath: "/unused-test-video.mp4"))
  }
}

private struct ReplayRepository: StudentReplayVideoRepository {
  let videos: [StudentVideo]
  func fetchVideos(studentID: UUID) async throws -> [StudentVideo] { videos }
  func playbackURL(videoID: UUID) async throws -> URL {
    URL(fileURLWithPath: "/unused-test-video.mp4")
  }
}

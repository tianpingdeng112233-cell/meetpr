import AVFoundation
import CoreModels
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor
struct VideoReplayTests {
  @Test func barUsesDeliveryStateProgressAndLocalAvailability() {
    func content(_ status: VideoAttachment.Status, _ progress: Double?, local: Bool = true)
      -> VideoReplayContent
    {
      VideoReplayContent(
        state: .resolve(status: status, isPreparing: false, cameraAvailable: true),
        progress: progress, hasLocalVideo: local)
    }

    let delivered = content(.uploaded, 1)
    #expect(delivered.title == StudentStrings.localized(.videoAttachmentV3Controls006))
    #expect(delivered.progress == nil)
    #expect(delivered.actions == [.replace, .delete])
    let pending = content(.pending, nil)
    #expect(pending.title == StudentStrings.localized(.studentBlackGoldChatView025))
    #expect(pending.progress == nil)
    let sending = content(.uploading, 0.42)
    #expect(sending.title == pending.title + " · 42%")
    #expect(sending.progress == 0.42)
    #expect(sending.actions == [.replace, .delete])
    let failed = content(.failed, 0.5)
    #expect(failed.title == StudentStrings.localized(.videoAttachmentV3Controls008))
    #expect(failed.progress == nil)
    #expect(failed.showsLocalHint)
    #expect(!content(.failed, nil, local: false).showsLocalHint)
    #expect(failed.actions == [.retry, .replace, .delete])
  }
}

extension VideoReplayTests {
  @Test(arguments: [true, false])
  func deletionRequiresConfirmationAndCanBeCancelled(delivered: Bool) throws {
    let attachmentID = UUID()
    var selected: UUID?
    var removed: [UUID] = []
    let content = VideoReplayContent(
      state: .attached(cameraAvailable: true, canDelete: true, delivered: delivered),
      progress: nil, hasLocalVideo: false)
    let panel = VideoReplayPanel(
      content: content, attachmentID: attachmentID, canEdit: { true }, busy: false,
      confirmation: Binding(get: { selected }, set: { selected = $0 }),
      pause: {}, replace: {}, retry: {}, delete: { removed.append($0) }, stage: { Text("Stage") }
    )
    func tap(_ identifier: String) throws {
      try panel.inspect().find(viewWithAccessibilityIdentifier: identifier).button().tap()
    }
    try tap("videoReplay.delete")
    #expect(removed.isEmpty)
    let message = StudentStrings.localized(
      delivered ? .replayDeleteDelivered : .replayDeleteSending)
    _ = try panel.inspect().find(text: message)
    try tap("videoReplay.cancel")
    #expect(selected == nil)
    #expect(removed.isEmpty)
    try tap("videoReplay.delete")
    try tap("videoReplay.confirm")
    #expect(removed == [attachmentID])
    #expect(selected == nil)
  }

  @Test func legacyPlaybackDoesNotUseUnexportedOriginalOrRefreshMissingLocal() async throws {
    let harness = VideoUploadHarness()
    defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
    let record = try await harness.manager.retainForSet(
      sourceURL: harness.sourceURL, draftID: UUID(), studentID: UUID(), trainingDate: .now)
    #expect(try await harness.manager.playbackSource(attachmentID: record.id) == nil)
    let gone = harness.filesDirectory.appending(path: "gone.mp4")
    await #expect(throws: VideoAttachmentPlaybackError.self) {
      try await VideoAttachmentPlaybackSource.local(gone).retryURL(attachmentID: record.id) { _ in
        Issue.record("Legacy playback requested a remote URL")
        return gone
      }
    }
  }

  @Test func pendingVideoCanPlayBeforeExportAndBinding() async throws {
    let harness = VideoUploadHarness()
    defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
    let record = try await harness.manager.retainForSet(
      sourceURL: harness.sourceURL, draftID: UUID(), studentID: UUID(), trainingDate: .now)
    let source = try await harness.manager.playbackSource(
      attachmentID: record.id, trainingReplay: true)
    let retained = try #require(await harness.manager.retainedSourceURL(recordID: record.id))
    #expect(source == .local(retained))
  }
}

extension VideoReplayTests {
  @Test func replayKeepsItsPlayerAcrossDeliveryAndResetsForReplacement() throws {
    let playback = SetEntryVideoPlayer()
    defer { playback.stop() }
    var attachment = VideoAttachment(
      id: UUID(), setLogID: UUID(), studentID: UUID(), status: .uploading,
      contentType: "video/mp4", durationSeconds: 10, sizeBytes: 100, recordedAt: .now)
    playback.load(attachmentID: attachment.id, source: .local(URL(filePath: "/tmp/local.mov")))
    let player = try #require(playback.player)
    #expect(!playback.state.isPlaying)
    playback.state.updateDuration(10)
    playback.seek(to: 4)
    playback.setSpeed(.half)
    playback.togglePlayback()
    attachment.status = .uploaded
    attachment.remoteAttachmentID = UUID()
    playback.load(attachmentID: attachment.id, source: .remote(URL(filePath: "/tmp/remote.mov")))
    #expect(playback.player === player)
    #expect(playback.state.position == 4)
    #expect(playback.state.speed == .half)
    #expect(playback.state.isPlaying)
    playback.load(attachmentID: UUID(), source: .local(URL(filePath: "/tmp/new.mov")))
    #expect(playback.player !== player)
    #expect(playback.state.position == 0)
    #expect(!playback.state.isPlaying)
  }

  @Test func scrubbingRespectsPauseAndLeavingTheApp() {
    let playback = SetEntryVideoPlayer()
    defer { playback.stop() }
    playback.load(attachmentID: UUID(), source: .local(URL(filePath: "/tmp/local.mov")))
    playback.state.updateDuration(12)
    playback.beginScrubbing()
    playback.endScrubbing()
    #expect(!playback.state.isPlaying)
    playback.togglePlayback()
    playback.beginScrubbing()
    playback.seek(to: 6)
    playback.beginScrubbing()
    #expect(!playback.state.isPlaying)
    playback.endScrubbing()
    #expect(playback.state.isPlaying)
    playback.beginScrubbing()
    playback.pause()
    playback.endScrubbing()
    #expect(!playback.state.isPlaying)
  }
}

extension VideoReplayTests {
  @Test func missingOriginalCanRefreshToTheDeliveredCopy() async throws {
    let harness = VideoUploadHarness()
    defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
    var root = URL(filePath: #filePath)
    for _ in 0..<7 { root.deleteLastPathComponent() }
    let delivered = harness.filesDirectory.appending(path: "delivered.mp4")
    try FileManager.default.copyItem(
      at: root.appending(path: "MeetPR/Resources/coach-demo-video.mp4"), to: delivered)
    let draft = SetSyncQueueTests.draft()
    let record = VideoAttachment(
      id: UUID(), setLogID: UUID(), studentID: UUID(), status: .uploaded,
      contentType: "video/mp4", durationSeconds: 10, sizeBytes: 100,
      localFileName: delivered.lastPathComponent, recordedAt: .now)
    try await harness.repository.save(record)
    let uploads = VideoAttachmentViewModel(manager: harness.manager)
    uploads.apply(.updated(record, progress: 1))
    let workout = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore()),
      logs: InMemoryStudentTrainingLogRepository())
    let sheet = AllDayVideoSheet(
      draft: draft, viewModel: workout, studentID: record.studentID, trainingDate: .now,
      videoViewModel: uploads, attachment: record, notifications: nil)
    let playback = sheet.playback
    defer { playback.stop() }
    let missing = harness.filesDirectory.appending(path: "gone.mp4")
    playback.load(attachmentID: record.id, source: .local(missing))
    let original = try #require(playback.player?.currentItem)
    playback.togglePlayback()
    let section = VideoAttachmentSection(
      draftID: draft.id, studentID: record.studentID, trainingDate: .now, videoViewModel: uploads,
      playback: playback, initialSetLogID: record.setLogID, resolveSetLogID: { nil },
      replay: .init(attachment: record, canEdit: { true }, close: {}))
    ViewHosting.host(view: section)
    defer { ViewHosting.expel() }
    try await waitUntilOnMain { playback.player?.currentItem !== original }
    #expect(original.status == .failed)
    #expect((playback.player?.currentItem?.asset as? AVURLAsset)?.url == delivered)
    #expect(!playback.hasError)
    #expect(playback.state.isPlaying)
  }
}

extension VideoReplayTests {
  @Test func expiredPermissionRejectsVisibleConfirmationAndDismissesIt() throws {
    let id = UUID()
    var selected: UUID? = id
    var writable = true
    let panel = VideoReplayPanel(
      content: .init(state: .failed, progress: nil, hasLocalVideo: false), attachmentID: id,
      canEdit: { writable }, busy: false,
      confirmation: Binding(get: { selected }, set: { selected = $0 }),
      pause: {}, replace: { Issue.record("replaced") }, retry: { Issue.record("retried") },
      delete: { _ in Issue.record("deleted") }, stage: { Text("Stage") })
    let confirm = try panel.inspect().find(viewWithAccessibilityIdentifier: "videoReplay.confirm")
      .button()
    let bar = try panel.inspect().find(VideoReplayBar.self).actualView()
    writable = false
    try confirm.tap()
    bar.action(.replace)
    bar.action(.retry)
    #expect(selected == nil)
  }

  @Test func missingSheetNeverConsumesAnotherReplaysAttachment() {
    let uploads = VideoAttachmentViewModel(manager: VideoUploadHarness().manager)
    func missing() -> VideoAttachment {
      VideoAttachment(
        id: UUID(), setLogID: UUID(), studentID: UUID(), status: .failed,
        contentType: "video/mp4", durationSeconds: 1, sizeBytes: 1, recordedAt: .now)
    }
    let mine = missing()
    let other = missing()
    let host = VideoMissingFileHost(model: uploads, attachmentID: mine.id, context: { _ in "A" })
    uploads.missingAttachment = mine
    let sheet = host.presented
    #expect(sheet.wrappedValue == mine)
    uploads.missingAttachment = other
    #expect(sheet.wrappedValue == nil)
    sheet.wrappedValue = nil
    #expect(uploads.missingAttachment == other)
    let outer = VideoMissingFileHost(model: uploads, context: { _ in "B" })
    #expect(outer.presented.wrappedValue == other)
  }

  @Test func albumSourceResolvesAgainAfterOriginalDisappearsDuringAuthorization() async throws {
    let harness = VideoUploadHarness()
    defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
    var record = try await harness.manager.retainForSet(
      sourceURL: harness.sourceURL, draftID: UUID(), studentID: UUID(), trainingDate: .now)
    let retained = try #require(await harness.manager.retainedSourceURL(recordID: record.id))
    let playback = SetEntryVideoPlayer()
    defer { playback.stop() }
    playback.load(attachmentID: record.id, source: .local(retained))
    let model = VideoAttachmentViewModel(manager: harness.manager)
    model.apply(.updated(record, progress: 0))
    let section = VideoAttachmentSection(
      draftID: UUID(), studentID: record.studentID, trainingDate: .now, videoViewModel: model,
      playback: playback, initialSetLogID: record.setLogID, resolveSetLogID: { nil },
      replay: .init(attachment: record, canEdit: { true }, close: {}))
    let view = try section.inspect().find(SetEntryVideoPlayerView.self).actualView()
    let resolve = view.albumSource(attachmentID: record.id, original: retained)
    let delivered = harness.filesDirectory.appending(path: "delivered.mp4")
    try FileManager.default.moveItem(at: retained, to: delivered)
    record.status = .uploaded
    record.localFileName = delivered.lastPathComponent
    try await harness.repository.save(record)
    #expect(try await resolve() == delivered)
  }
}

extension VideoReplayTests {
  @Test func missingReplacementStaysBusyThroughPendingRetry() async throws {
    let harness = VideoUploadHarness()
    defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
    let model = VideoAttachmentViewModel(manager: harness.manager)
    let record = try await harness.manager.retainForSet(
      sourceURL: harness.sourceURL, draftID: UUID(), studentID: UUID(), trainingDate: .now)
    let retained = try #require(await harness.manager.retainedSourceURL(recordID: record.id))
    try FileManager.default.removeItem(at: retained)
    await harness.manager.retry(attachmentID: record.id)
    model.missingAttachment = record
    var restored = false
    let host = VideoMissingFileHost(
      model: model, attachmentID: record.id, context: { _ in "" },
      onRestored: {
        restored = true
        #expect(!model.beginReplayAction(record.id))
      })
    await host.restore(record, from: harness.sourceURL)
    #expect(restored)
    #expect(!model.busyReplays.contains(record.id))
  }

  @Test func replayWriteAccessTracksCutoffCoachAndCurrentDay() async throws {
    let student = UUID()
    let original = StudentAddedTestPlan.unsettledDemo()
    let day = original.days[0].replacingCompletion(completedAt: .now, source: "manual")
    let next = original.days[1]
    let plan = StudentPlanView(
      cycleID: original.cycleID, weekIndex: 1, startDate: original.startDate, days: [day, next])
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let elapsed = RecoveryLockedCounter()
    let now = Date()
    let rows = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
    let recorded = TodayWorkoutViewModel.makeLog(
      from: try #require(rows.first), studentID: student, completed: true, failed: false,
      loggedAt: now)
    let workout = TodayWorkoutViewModel(
      plans: plans, logs: InMemoryStudentTrainingLogRepository(seed: [recorded]),
      now: { now.addingTimeInterval(Double(elapsed.value) * 90000) })
    await workout.load(dayID: day.id, studentID: student)
    let draft = try #require(workout.currentDrafts?.first)
    let open = try #require(workout.currentDrafts?.last)
    let uploads = VideoAttachmentViewModel(manager: VideoUploadHarness().manager)
    func sheet(
      _ notifications: StudentNotificationsCoordinator?, for row: TodayWorkoutSetRowDraft? = nil
    ) -> AllDayVideoSheet {
      AllDayVideoSheet(
        draft: row ?? draft, viewModel: workout, studentID: student,
        trainingDate: day.scheduledDate,
        dayID: day.id, videoViewModel: uploads, attachment: nil, notifications: notifications)
    }
    let unbound = StudentNotificationsCoordinator(
      plans: plans,
      feedback: FeedbackInboxViewModel(repository: InMemoryStudentFeedbackRepository()),
      evaluation: StudentEvaluationSummaryViewModel(
        summaries: InMemoryEvaluationSummaryRepository(), plans: plans,
        readStore: InMemoryEvaluationSummaryReadStore()),
      activeCoach: nil, chatContext: nil)
    let replay = sheet(nil)
    #expect(replay.canEdit)
    #expect(!sheet(unbound).canEdit)
    elapsed.increment()
    #expect(!replay.canEdit)
    // An open set of a finished day can still be caught up on, video included (spec 135).
    #expect(sheet(nil, for: open).canEdit)
    await workout.load(dayID: next.id, studentID: student)
    #expect(!replay.canEdit)
  }
}

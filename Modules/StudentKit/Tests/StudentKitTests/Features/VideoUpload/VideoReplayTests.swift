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
    var removed = 0
    let content = VideoReplayContent(
      state: .attached(cameraAvailable: true, canDelete: true, delivered: delivered),
      progress: nil, hasLocalVideo: false)
    let panel = VideoReplayPanel(
      content: content, attachmentID: attachmentID, canEdit: true, busy: false,
      confirmation: Binding(get: { selected }, set: { selected = $0 }),
      pause: {}, replace: {}, retry: {}, delete: { removed += 1 }, stage: { Text("Stage") }
    )
    func tap(_ identifier: String) throws {
      try panel.inspect().find(viewWithAccessibilityIdentifier: identifier).button().tap()
    }
    try tap("videoReplay.delete")
    #expect(removed == 0)
    let message = StudentStrings.localized(
      delivered ? .replayDeleteDelivered : .replayDeleteSending)
    _ = try panel.inspect().find(text: message)
    try tap("videoReplay.cancel")
    #expect(selected == nil)
    #expect(removed == 0)
    try tap("videoReplay.delete")
    try tap("videoReplay.confirm")
    #expect(removed == 1)
    #expect(selected == nil)
  }

  @Test func pendingVideoCanPlayBeforeExportAndBinding() async throws {
    let harness = VideoUploadHarness()
    defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
    let record = try await harness.manager.retainForSet(
      sourceURL: harness.sourceURL, draftID: UUID(), studentID: UUID(), trainingDate: .now)
    let source = try await harness.manager.playbackSource(attachmentID: record.id)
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
  @Test func missingOriginalCanRefreshToTheDeliveredCopy() async {
    let playback = SetEntryVideoPlayer()
    defer { playback.stop() }
    let attachmentID = UUID()
    let missing = URL(filePath: "/tmp/" + UUID().uuidString)
    let delivered = URL(filePath: "/tmp/delivered.mov")
    playback.load(attachmentID: attachmentID, source: .local(missing))
    var requested: UUID?
    await playback.retry { id in
      requested = id
      return delivered
    }
    #expect(requested == attachmentID)
    #expect(!playback.hasError)
  }
}

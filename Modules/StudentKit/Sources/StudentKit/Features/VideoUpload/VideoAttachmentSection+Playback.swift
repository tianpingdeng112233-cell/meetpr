import SwiftUI

extension VideoAttachmentSection {
  var playerFailure: String? {
    guard playback.hasError, automaticallyRetried, !isLoadingPlayback else { return nil }
    return StudentStrings.localized(.videoAttachmentSection004)
  }

  func playAttachment() {
    playbackLoadRevision += 1
  }

  func retryPlayback() {
    guard playback.player != nil else {
      playAttachment()
      return
    }
    guard !isLoadingPlayback else { return }
    isLoadingPlayback = true
    Task {
      defer { isLoadingPlayback = false }
      await playback.retry { attachmentID in
        if replay != nil,
          let source = try await videoViewModel.playbackSource(attachmentID: attachmentID)
        {
          return source.url
        }
        return try await videoViewModel.freshRemotePlaybackURL(attachmentID: attachmentID)
      }
    }
  }

  func loadPlayback() async {
    guard let attachmentID = currentRecord?.id else {
      playback.stop()
      return
    }
    if replay != nil {
      guard playback.attachmentID != attachmentID else { return }
      playback.stop()
      hasLocalVideo = false
      automaticallyRetried = false
      deleteFailure = nil
    }
    isLoadingPlayback = true
    playbackErrorMessage = nil
    defer { isLoadingPlayback = false }
    do {
      guard let source = try await videoViewModel.playbackSource(attachmentID: attachmentID) else {
        guard !Task.isCancelled, currentRecord?.id == attachmentID else { return }
        playbackErrorMessage = StudentStrings.localized(.videoAttachmentSection003)
        return
      }
      guard !Task.isCancelled, currentRecord?.id == attachmentID else { return }
      if case .local = source { hasLocalVideo = true }
      playback.load(attachmentID: attachmentID, source: source)
    } catch {
      guard !Task.isCancelled, currentRecord?.id == attachmentID else { return }
      playbackErrorMessage = StudentStrings.localized(.videoAttachmentSection004)
    }
  }

}

import SwiftUI

extension VideoAttachmentSection {
  var playerFailure: String? {
    guard playback.hasError, automaticallyRetried, !isLoadingPlayback else { return nil }
    return StudentStrings.localized(.videoAttachmentSection004)
  }

  func playAttachment() {
    playbackLoadRevision += 1
  }

  func deletionFailure(_ id: UUID) -> String? {
    videoViewModel.failedReplayDeletions.contains(id)
      ? StudentStrings.localized(.accountSecurityViewModels002) : nil
  }

  func clearDeletionFailure() {
    if replay != nil, let id = currentRecord?.id { videoViewModel.clearReplayFailure(id) }
  }

  /// The same attachment now holds other footage, so the old player must go.
  func reloadRestoredVideo() {
    playback.stop()
    playAttachment()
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
      await playback.retry(trainingReplay: replay != nil) { attachmentID in
        if replay != nil,
          let source = try await videoViewModel.playbackSource(
            attachmentID: attachmentID, trainingReplay: true)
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
    }
    isLoadingPlayback = true
    playbackErrorMessage = nil
    defer { isLoadingPlayback = false }
    do {
      guard
        let source = try await videoViewModel.playbackSource(
          attachmentID: attachmentID, trainingReplay: replay != nil)
      else {
        guard !Task.isCancelled, currentRecord?.id == attachmentID else { return }
        playbackErrorMessage = StudentStrings.localized(.videoAttachmentSection003)
        return
      }
      guard !Task.isCancelled, currentRecord?.id == attachmentID else { return }
      // A cut-off file still plays from disk but cannot be sent again.
      if case .local = source {
        hasLocalVideo = await !videoViewModel.manager.needsReplacement(attachmentID: attachmentID)
      }
      guard !Task.isCancelled, currentRecord?.id == attachmentID else { return }
      playback.load(attachmentID: attachmentID, source: source)
    } catch {
      guard !Task.isCancelled, currentRecord?.id == attachmentID else { return }
      playbackErrorMessage = StudentStrings.localized(.videoAttachmentSection004)
    }
  }

  func retryAttachment() {
    guard !busy, let record = rowState?.attachment else { return }
    if let replay {
      guard replay.canEdit(), videoViewModel.beginReplayAction(record.id) else { return }
    }
    busy = true
    Task {
      defer {
        if replay != nil { videoViewModel.endReplayAction(record.id) }
        busy = false
      }
      if let replay {
        guard replay.canEdit(), rowState?.attachment.id == record.id else { return }
      }
      if record.pendingDraftID != nil {
        await videoViewModel.retryPending(
          setLogID: record.setLogID, resolveSetLogID: { await ensureSetLogID() })
      } else {
        await videoViewModel.retry(setLogID: record.setLogID)
      }
    }
  }

  func removeAttachment(confirmedReplayID: UUID? = nil) {
    guard !busy, let record = rowState?.attachment else { return }
    if replay != nil, record.id != confirmedReplayID { return }
    busy = true
    Task {
      defer { busy = false }
      if let replay {
        guard replay.canEdit(), rowState?.attachment.id == record.id else { return }
      }
      guard videoViewModel.rowStates[record.setLogID]?.attachment.id == record.id else { return }
      await videoViewModel.remove(setLogID: record.setLogID, confirmedReplayID: confirmedReplayID)
    }
  }

}

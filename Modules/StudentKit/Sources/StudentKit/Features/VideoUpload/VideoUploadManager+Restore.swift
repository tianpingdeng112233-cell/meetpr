import CoreModels
import Foundation

extension VideoUploadManager {
  /// App-launch recovery reconnects to restored background tasks, resumes any
  /// locally persisted retry window, and finishes complete when all ETags are
  /// already present.
  public func recoverInterruptedUploads(studentID: UUID) async {
    #if DEBUG
      if VideoUploadLegacyFixture.enabled && filesDirectory.lastPathComponent == "spec122-upgrade" {
        let records = try? await repository.fetchAll(studentID: studentID)
        await VideoUploadLegacyFixture.seedTimeoutIfNeeded(
          directory: filesDirectory, record: records?.first)
      }
    #endif
    await failureNotifier.cancelLegacyTimeouts()
    activateBackgroundHandling()
    if let records = try? await repository.fetchAll(studentID: studentID), !records.isEmpty {
      for var record in records where record.awaitsStudentLogin && record.studentID == studentID {
        guard !Task.isCancelled, (try? requireLiveSnapshotGeneration(from: record)) != nil else {
          continue
        }
        record.awaitsStudentLogin = false
        try? await repository.save(record)
      }
    }
    recoveringStudentIDs.insert(studentID)
    await flushPendingLocalCleanups()
    await cleanTerminalChunkFiles(studentID: studentID)
    #if MEETPR_VBT
      Task { await cleanRetainedVideos(studentID: studentID) }
    #else
      await cleanRetainedVideos(studentID: studentID)
    #endif
    await flushPendingRemoteCleanups()
    guard await !service.isBackgroundWakeActive() else { return }
    await markMissingPendingSources(studentID: studentID)
    _ = await recoverDormantUploads(studentID: studentID)
  }

  private func markMissingPendingSources(studentID: UUID) async {
    let records = (try? await repository.fetchAll(studentID: studentID)) ?? []
    for record in records where record.pendingDraftID != nil && record.status != .failed {
      if retainedSourceURL(recordID: record.id) == nil,
        let generation = try? requireLiveSnapshotGeneration(from: record)
      {
        await transitionToTerminalFailure(
          record, abandonsRemoteSession: false, generation: generation)
      }
    }
  }

  public func resumeInForeground(studentID: UUID) async {
    lastForegroundResume = (studentID, UUID())
    await networkAvailabilityChanged(true)
    guard await !service.isBackgroundWakeActive() else { return }
    let records = (try? await repository.fetchAll(studentID: studentID)) ?? []
    for record in records
    where !record.awaitsStudentLogin && record.status != .failed && record.status != .uploaded
      && record.pendingDraftID == nil
    {
      if record.transfer.consecutiveExportInterruptions != nil,
        let generation = record.uploadGeneration, scheduledRetryGenerations[record.id] == generation
      {
        scheduledRetries.removeValue(forKey: record.id)?.cancel()
        scheduledRetryGenerations[record.id] = nil
      }
      if let deadline = record.transfer.retryPartAfter, deadline > now(),
        activeUploads[record.id] == nil, scheduledRetryGenerations[record.id] == nil,
        let generation = try? requireLiveSnapshotGeneration(from: record)
      {
        await resumePartBackoffEarly(record, generation: generation)
        continue
      }
      if let generation = record.uploadGeneration,
        !(await service.pendingPartNumbers(recordID: record.id, generation: generation)).isEmpty
      {
        continue
      }
      _ = await recoverDormantUpload(record)
    }
  }

  func recoverDormantUploads(studentID: UUID) async -> [Task<Void, Never>] {
    let records = (try? await repository.fetchAll(studentID: studentID)) ?? []
    var startedTasks: [Task<Void, Never>] = []
    for record in records
    where !record.awaitsStudentLogin && record.status != .uploaded && record.status != .failed
      && record.pendingDraftID == nil
    {
      if let task = await recoverDormantUpload(record) {
        startedTasks.append(task)
      }
    }
    return startedTasks
  }

  func resumePendingExports(_ ids: Set<UUID>) async {
    guard !ids.isEmpty, let waking = service as? any UploadRecoveryWaking else { return }
    for id in ids {
      guard let record = try? await repository.fetch(id: id),
        record.status == .pending, record.pendingDraftID == nil,
        record.sizeBytes == 0, record.remoteAttachmentID == nil,
        !record.awaitsStudentLogin, record.transfer.retryDeadline == nil,
        await waking.isCurrentStudent(record.studentID), await VideoExportInterruption.isForeground
      else { continue }
      _ = await recoverDormantUpload(record)
    }
  }

  private func canRecover(_ id: UUID) -> Bool {
    activeUploads[id] == nil && scheduledRetryGenerations[id] == nil
      && !retainingSourceRecordIDs.contains(id) && !removingRecordIDs.contains(id)
  }

  private func recoverDormantUpload(_ record: VideoAttachment) async -> Task<Void, Never>? {
    guard canRecover(record.id) else { return nil }
    // fetchAll and earlier cleanup calls suspend. A real OS wake that registers
    // during that window owns the URLSession tasks and must win before manual
    // recovery invalidates their generation or cancels them.
    guard await !service.isBackgroundWakeActive() else { return nil }
    // A user-initiated launch has no OS background-session completion handler.
    // URLSession may still enumerate force-quit tasks that can never make
    // forward progress, so pending-task enumeration is not proof of liveness.
    // The service atomically arbitrates cancellation against handler storage.
    // Once manual recovery wins, the harvesting marker keeps wake sweeps away;
    // advancing and persisting the generation before cancellation rejects old
    // callbacks throughout the cancellation await. The replacement pipeline
    // then rebuilds from only the ETags committed before the harvest began.
    guard manualHarvestingRecordIDs.insert(record.id).inserted else { return nil }
    defer { manualHarvestingRecordIDs.remove(record.id) }
    // Claim under the completion-registry lock before committing a generation.
    // A handler that was already registered wins without any local mutation;
    // a later handler cannot revoke this claim while persistence suspends.
    guard let cancellationClaim = await service.claimBackgroundCancellation() else { return nil }
    // Seeding a cold key before this claim can leave an in-memory generation
    // with no matching persisted generation when the OS wins the race.
    // Completion also clears its generation, so nil alone cannot tell a
    // cold start from a record another foreground task already delivered.
    guard let current = try? await repository.fetch(id: record.id),
      current.status != .uploaded, current.status != .failed, current.pendingDraftID == nil,
      !current.awaitsStudentLogin, current.uploadGeneration == record.uploadGeneration,
      canRecover(record.id),
      let previousGeneration = try? requireLiveSnapshotGeneration(from: current)
    else {
      await service.releaseBackgroundCancellationClaim(cancellationClaim)
      return nil
    }
    nextUploadGeneration = max(nextUploadGeneration, previousGeneration)
    let harvestGeneration = advanceUploadGeneration(recordID: record.id)
    guard
      let harvestedRecord = try? await persistUploadGeneration(
        harvestGeneration,
        recordID: record.id
      ),
      (try? requireLiveWakeContext(recordID: record.id, generation: harvestGeneration)) != nil
    else {
      await service.releaseBackgroundCancellationClaim(cancellationClaim)
      return nil
    }
    await service.cancelParts(recordID: record.id, claim: cancellationClaim)
    guard
      (try? requireLiveWakeContext(recordID: record.id, generation: harvestGeneration)) != nil
    else {
      return nil
    }
    return await restartDormantUpload(harvestedRecord, generation: harvestGeneration)
  }

  private func restartDormantUpload(
    _ record: VideoAttachment,
    generation: Int
  ) async -> Task<Void, Never>? {
    guard (try? requireLiveWakeContext(recordID: record.id, generation: generation)) != nil else {
      return nil
    }
    let exportedFileExists = hasTransferFile(record)
    let sourceURL = exportedFileExists ? nil : retainedSourceURL(recordID: record.id)
    guard exportedFileExists || sourceURL != nil else {
      await transitionToTerminalFailure(record, generation: generation)
      return nil
    }
    guard (try? requireLiveWakeContext(recordID: record.id, generation: generation)) != nil else {
      return nil
    }
    return startUploadTask(
      recordID: record.id,
      sourceURL: sourceURL,
      previousGeneration: generation
    )
  }
}

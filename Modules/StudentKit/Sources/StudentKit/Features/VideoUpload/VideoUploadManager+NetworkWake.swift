import Foundation

/// Before a set ID or signed URL exists there is no part PUT for iOS to resume.
/// A file download from the existing public health endpoint supplies a URLSession
/// wake for that account, including when only a complete request is outstanding.
protocol UploadRecoveryWaking: Sendable {
  func requestWake(studentID: UUID, after seconds: TimeInterval) async
  func isCurrentStudent(_ id: UUID) async -> Bool
}

enum VideoUploadWakeContext {
  @TaskLocal static var schedulesBackgroundParts = false
}

extension VideoUploadManager {
  func observedNetworkPath(_ available: Bool) async {
    guard lastNetworkAvailable != nil else {
      lastNetworkAvailable = available
      return
    }
    lastNetworkAvailable = available
    await networkAvailabilityChanged(available)
  }

  func networkAvailabilityChanged(_ available: Bool) async {
    lastNetworkChangeAt = now()
    guard available else { return }

    await registerRestoredBackoffs()
    let retryContexts = scheduledRetryGenerations
    await flushPendingRemoteCleanups()
    for (recordID, generation) in retryContexts {
      guard scheduledRetryGenerations[recordID] == generation,
        isLiveRetryContext(recordID: recordID, generation: generation)
      else { continue }
      guard let record = try? await repository.fetch(id: recordID),
        let firstFailureAt = record.firstUploadFailureAt,
        record.transfer.consecutiveExportInterruptions == nil,
        scheduledRetryGenerations[recordID] == generation
      else { continue }
      scheduledRetries[recordID]?.cancel()
      scheduledRetries[recordID] = nil
      scheduledRetryGenerations[recordID] = nil
      guard isLiveRetryContext(recordID: recordID, generation: generation) else { continue }
      if record.transfer.retryPartAfter != nil {
        await resumePartBackoffEarly(record, generation: generation)
        continue
      }
      scheduleRetry(
        record: record,
        firstFailureAt: firstFailureAt,
        networkState: .restored,
        generation: generation
      )
    }
  }

  /// A background relaunch can see a persisted deadline before this process owns a timer.
  private func registerRestoredBackoffs() async {
    for studentID in recoveringStudentIDs {
      let records = (try? await repository.fetchAll(studentID: studentID)) ?? []
      for record in records
      where record.status == .pending && record.pendingDraftID == nil
        && record.transfer.retryDeadline != nil && record.firstUploadFailureAt != nil
        && activeUploads[record.id] == nil && scheduledRetryGenerations[record.id] == nil
      {
        scheduledRetryGenerations[record.id] = try? requireLiveSnapshotGeneration(from: record)
      }
    }
  }

  func requestNetworkWake(for studentID: UUID, after delay: TimeInterval) async {
    await (service as? any UploadRecoveryWaking)?.requestWake(studentID: studentID, after: delay)
  }

  func resumeNetworkWake(studentID: UUID, token: BackgroundUploadEventToken) async {
    defer { BackgroundUploadCompletionRegistry.shared.acknowledgeEvent(token) }
    let inBackground = await service.isBackgroundWakeActive()
    await VideoUploadWakeContext.$schedulesBackgroundParts.withValue(inBackground) {
      await resumeNetworkWake(studentID: studentID, inBackground: inBackground)
    }
  }

  private func resumeNetworkWake(studentID: UUID, inBackground: Bool) async {
    guard let waking = service as? any UploadRecoveryWaking,
      await waking.isCurrentStudent(studentID)
    else { return }
    recoveringStudentIDs.insert(studentID)
    await flushPendingRemoteCleanups()
    let existing = activeUploadOwnerships
    await completionRecovery?(self)
    let records = (try? await repository.fetchAll(studentID: studentID)) ?? []
    for record in records
    where record.pendingDraftID == nil && record.status != .failed && record.status != .uploaded {
      if let task = activeUploads[record.id] {
        if inBackground && existing[record.id] != activeUploadOwnerships[record.id] {
          await task.value
        }
        continue
      }
      // The foreground owner may still be returning from its pending save.
      if retainingSourceRecordIDs.contains(record.id) || record.awaitsStudentLogin { continue }
      if await holdsUploadBackoff(record) { continue }
      scheduledRetries.removeValue(forKey: record.id)?.cancel()
      scheduledRetryGenerations[record.id] = nil
      if !hasTransferFile(record), let source = retainedSourceURL(recordID: record.id) {
        let task = startUploadTask(
          recordID: record.id, sourceURL: source, previousGeneration: record.uploadGeneration)
        if inBackground { await task.value }
      } else {
        await continueDuringBackgroundWake(record)
      }
    }
    await completionRecovery?(self)
    if records.contains(where: { $0.pendingDraftID != nil && $0.status != .failed }) {
      await requestNetworkWake(for: studentID, after: 60)
    }
  }
}

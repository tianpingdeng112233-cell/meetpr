import Analytics
import CoreModels
import Foundation
import Networking

extension VideoUploadManager {
  /// Resumes from the persisted ETags unless the remote session was invalidated.
  private func recordManualRetry(_ record: VideoAttachment, manual: Bool) {
    if manual { delivery("retry", record) }
  }

  public func retry(attachmentID: UUID) async {
    await retry(attachmentID: attachmentID, manual: true)
  }

  func retry(attachmentID: UUID, manual: Bool) async {
    if let finishing = activeUploads[attachmentID] {
      guard (try? await repository.fetch(id: attachmentID))?.status == .failed else { return }
      await finishing.value
    }
    guard !removingRecordIDs.contains(attachmentID),
      activeUploads[attachmentID] == nil,
      var record = try? await repository.fetch(id: attachmentID),
      !record.awaitsStudentLogin,
      VideoDeliveryPresentation.hasFailure(record) || record.firstUploadFailureAt != nil
        || record.pendingDraftID != nil
    else { return }
    if record.status != .failed, let deadline = record.transfer.retryDeadline, deadline > now() {
      return
    }
    recordManualRetry(record, manual: manual)
    let sourceURL: URL?
    if hasTransferFile(record) {
      sourceURL = nil
    } else if let retainedSourceURL = retainedSourceURL(recordID: attachmentID) {
      sourceURL = retainedSourceURL
    } else {
      await reportMissingFile(record)
      return
    }

    // Own the handoff until the task is registered, including across the pending save.
    guard record.pendingDraftID == nil,
      let retryGeneration = try? requireLiveSnapshotGeneration(from: record),
      retainingSourceRecordIDs.insert(attachmentID).inserted
    else { return }
    defer { retainingSourceRecordIDs.remove(attachmentID) }
    scheduledRetries.removeValue(forKey: attachmentID)?.cancel()
    scheduledRetryGenerations[attachmentID] = nil
    await service.cancelParts(recordID: attachmentID)
    guard isLiveRetryContext(recordID: attachmentID, generation: retryGeneration) else { return }
    record.transfer.retryRequestAfter = nil
    record.transfer.retryPartAfter = nil
    record.transfer.retryCompleteAfter = nil
    record.transfer.sessionRestarts = 0
    record.transfer.completeSessionRestarts = nil
    record.transfer.consecutiveExportInterruptions = nil
    record.uploadRetryCount = 0
    record.firstUploadFailureAt = nil
    record.status = .pending
    try? await repository.save(record)
    guard isLiveRetryContext(recordID: attachmentID, generation: retryGeneration) else { return }
    broadcast(.updated(record, progress: 0))
    startUploadTask(
      recordID: attachmentID,
      sourceURL: sourceURL,
      previousGeneration: retryGeneration
    )
  }

  private func reportMissingFile(_ stored: VideoAttachment) async {
    var record = stored
    let wasFailed = record.status == .failed
    guard let generation = try? requireLiveSnapshotGeneration(from: record) else { return }
    record.status = .failed
    record.uploadGeneration = generation
    do { try await repository.save(record) } catch { return }
    guard isLiveRetryContext(recordID: record.id, generation: generation) else { return }
    broadcast(.updated(record, progress: nil))
    if !wasFailed {
      let records = (try? await repository.fetchAll(studentID: record.studentID)) ?? []
      await failureNotifier.notifyTerminalFailures(
        count: records.filter(VideoDeliveryPresentation.hasFailure).count,
        destination: UploadFailureDestination(
          setLogID: record.setLogID, trainingDate: record.trainingDate))
    }
    broadcast(
      .retryUnavailable(setLogID: record.setLogID, attachmentID: record.id, reason: .sourceMissing))
  }

  public func retry(setLogID: UUID) async {
    guard
      let attachment = try? await repository.fetch(setLogID: setLogID)
        .last(where: VideoDeliveryPresentation.hasFailure)
    else { return }
    await retry(attachmentID: attachment.id)
  }

  func isLiveRetryContext(recordID: UUID, generation: Int) -> Bool {
    (try? requireLiveWakeContext(recordID: recordID, generation: generation)) != nil
  }

  @discardableResult
  func scheduleRetry(
    record: VideoAttachment,
    firstFailureAt: Date,
    networkState: UploadRetryScheduler.NetworkState,
    generation: Int, delayIndex: Int? = nil, minimumDelay: TimeInterval? = nil
  ) -> Task<Void, Never>? {
    guard isLiveRetryContext(recordID: record.id, generation: generation) else { return nil }
    let deadline = record.transfer.retryCompleteAfter?.timeIntervalSince(now()) ?? 0
    let delay = minimumDelay ?? deadline
    let decision: UploadRetryScheduler.Decision =
      delay > 0
      ? .retryAfter(delay)
      : retryScheduler.decision(
        failure: .transient,
        retryCount: delayIndex ?? record.uploadRetryCount,
        firstFailureAt: firstFailureAt,
        now: now(),
        networkState: networkState
      )
    switch decision {
    case .retryNow:
      startRecoveredUpload(record, generation: generation)
      return nil
    case .retryAfter(let seconds):
      scheduledRetries[record.id]?.cancel()
      scheduledRetryGenerations[record.id] = generation
      let task = Task { [weak self] in
        do {
          try await Task.sleep(for: .seconds(seconds))
          await self?.retryTimerFired(recordID: record.id, generation: generation)
        } catch {}
      }
      scheduledRetries[record.id] = task
      return task
    case .terminalFailure:
      return Task { [weak self] in
        await self?.transitionToTerminalFailure(record, generation: generation)
      }
    }
  }

  func retryTimerFired(recordID: UUID, generation: Int) async {
    guard scheduledRetryGenerations[recordID] == generation,
      isLiveRetryContext(recordID: recordID, generation: generation)
    else { return }
    guard let record = try? await repository.fetch(id: recordID),
      !record.awaitsStudentLogin, record.status != .uploaded, record.status != .failed,
      record.firstUploadFailureAt != nil || record.transfer.consecutiveExportInterruptions != nil,
      scheduledRetryGenerations[recordID] == generation,
      isLiveRetryContext(recordID: recordID, generation: generation)
    else { return }
    if let deadline = record.transfer.retryDeadline, deadline > now() {
      scheduleRetry(
        record: record, firstFailureAt: record.firstUploadFailureAt ?? now(),
        networkState: .available, generation: generation,
        minimumDelay: deadline.timeIntervalSince(now()))
      return
    }
    if let active = activeUploads[recordID] {
      await active.value
      guard scheduledRetryGenerations[recordID] == generation,
        isLiveRetryContext(recordID: recordID, generation: generation)
      else { return }
    }
    scheduledRetries.removeValue(forKey: recordID)?.cancel()
    scheduledRetryGenerations[recordID] = nil
    if record.transfer.consecutiveExportInterruptions != nil,
      await !VideoExportInterruption.isForeground
    {
      return
    }
    if record.transfer.retryPartAfter != nil,
      await shouldResumeBackgroundParts(recordID: recordID, generation: generation)
    {
      await continueDuringBackgroundWake(record)
    } else {
      startRecoveredUpload(record, generation: generation)
    }
  }

  func transitionToTerminalFailure(
    _ staleRecord: VideoAttachment,
    abandonsRemoteSession: Bool = true,
    generation: Int, diskFullCode: String? = nil
  ) async {
    guard
      var record = await prepareTerminalFailureRecord(
        staleRecord,
        abandonsRemoteSession: abandonsRemoteSession,
        generation: generation
      )
    else { return }
    if let diskFullCode {
      reportUpload(diskFullCode, record: &record)
      // All part tasks have been cancelled. Free reproducible chunks before
      // the atomic metadata write, retaining both the source and committed export.
      try? removeLocalFile(chunkDirectory(recordID: record.id))
      record.uploadGeneration = generation
    }
    record.status = .failed
    do {
      try await repository.save(record)
    } catch {
      return
    }
    guard isLiveRetryContext(recordID: record.id, generation: generation) else { return }
    broadcast(.updated(record, progress: nil))
    delivery("failed", record)
    mediaStage(.failed, record)
    // Terminal persistence owns the lifecycle transition. Physical cleanup is
    // subsequent best-effort work backed by a durable local intent and launch
    // sweep, so unlink failure cannot roll the record back to a retryable state.
    let cleanup = await removeChunkFiles(recordID: record.id)
    guard isLiveRetryContext(recordID: record.id, generation: cleanup.generation) else { return }
    let records = (try? await repository.fetchAll(studentID: record.studentID)) ?? []
    guard isLiveRetryContext(recordID: record.id, generation: cleanup.generation) else { return }
    await failureNotifier.notifyTerminalFailures(
      count: records.filter(VideoDeliveryPresentation.hasFailure).count,
      destination: UploadFailureDestination(
        setLogID: record.setLogID,
        trainingDate: record.trainingDate
      )
    )
    guard isLiveRetryContext(recordID: record.id, generation: cleanup.generation) else { return }
    await completionRecovery?(self)
  }

  private func prepareTerminalFailureRecord(
    _ staleRecord: VideoAttachment,
    abandonsRemoteSession: Bool,
    generation: Int
  ) async -> VideoAttachment? {
    guard isLiveRetryContext(recordID: staleRecord.id, generation: generation) else {
      return nil
    }
    guard var record = try? await repository.fetch(id: staleRecord.id),
      !record.awaitsStudentLogin, record.status != .uploaded
    else { return nil }
    guard isLiveRetryContext(recordID: record.id, generation: generation) else { return nil }
    scheduledRetries[record.id]?.cancel()
    scheduledRetries[record.id] = nil
    scheduledRetryGenerations[record.id] = nil
    await service.cancelParts(recordID: record.id)
    guard isLiveRetryContext(recordID: record.id, generation: generation) else { return nil }
    if abandonsRemoteSession {
      _ = await abandonRemoteSession(record: &record)
      guard isLiveRetryContext(recordID: record.id, generation: generation) else { return nil }
    }
    return record
  }

  private func startRecoveredUpload(_ record: VideoAttachment, generation: Int) {
    guard activeUploads[record.id] == nil,
      isLiveRetryContext(recordID: record.id, generation: generation)
    else { return }
    startUploadTask(
      recordID: record.id,
      sourceURL: recoveredSourceURL(for: record),
      previousGeneration: generation
    )
  }

  static func failureKind(for error: any Error) -> UploadRetryScheduler.FailureKind {
    UploadFailureClassification.classify(error, at: .part) == .actionable
      ? .deterministic : .transient
  }

  private func recoveredSourceURL(for record: VideoAttachment) -> URL? {
    guard !hasTransferFile(record) else { return nil }
    return retainedSourceURL(recordID: record.id)
  }
}

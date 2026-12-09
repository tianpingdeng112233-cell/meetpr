import Analytics
import CoreModels
import Foundation
import Networking

extension VideoUploadManager {
  /// Resumes from the persisted ETags unless the remote session was invalidated.
  public func retry(attachmentID: UUID) async {
    if let finishing = activeUploads[attachmentID] {
      guard (try? await repository.fetch(id: attachmentID))?.status == .failed else { return }
      await finishing.value
    }
    guard !removingRecordIDs.contains(attachmentID),
      activeUploads[attachmentID] == nil,
      var record = try? await repository.fetch(id: attachmentID),
      VideoDeliveryPresentation.hasFailure(record) || record.firstUploadFailureAt != nil
        || record.pendingDraftID != nil
    else { return }
    if record.status != .failed, let deadline = record.transfer.retryDeadline, deadline > now() {
      return
    }
    let sourceURL: URL?
    if hasTransferFile(record) {
      sourceURL = nil
    } else if let retainedSourceURL = retainedSourceURL(recordID: attachmentID) {
      sourceURL = retainedSourceURL
    } else {
      await reportMissingFile(record)
      return
    }

    guard record.pendingDraftID == nil,
      let retryGeneration = try? requireLiveSnapshotGeneration(from: record)
    else { return }
    scheduledRetries[attachmentID]?.cancel()
    scheduledRetries[attachmentID] = nil
    scheduledRetryGenerations[attachmentID] = nil
    await service.cancelParts(recordID: attachmentID)
    guard isLiveRetryContext(recordID: attachmentID, generation: retryGeneration) else { return }
    record.transfer.retryRequestAfter = nil
    record.transfer.retryPartAfter = nil
    record.transfer.retryCompleteAfter = nil
    record.transfer.sessionRestarts = 0
    record.transfer.completeSessionRestarts = nil
    record.uploadRetryCount = 0
    record.firstUploadFailureAt = nil
    record.status = .pending
    guard isLiveRetryContext(recordID: attachmentID, generation: retryGeneration) else { return }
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

  func handleUploadFailure(recordID: UUID, error: any Error, generation: Int) async {
    guard !Task.isCancelled, isLiveRetryContext(recordID: recordID, generation: generation),
      var record = try? await repository.fetch(id: recordID)
    else { return }
    guard !Task.isCancelled,
      isLiveRetryContext(recordID: recordID, generation: generation),
      record.status != .uploaded,
      record.status != .failed
    else { return }

    let wrapped = error as? UploadStageFailure
    let cause = wrapped?.cause ?? error
    let stage = wrapped?.stage ?? .part
    reportFailure(cause, at: stage, wrapped: wrapped, record: &record)
    record.firstUploadFailureAt = record.firstUploadFailureAt ?? now()
    if stage == .part && record.transfer.retryPartAfter.map({ $0 > now() }) == true
      && UploadFailureClassification.classify(cause, at: stage) == .network
    {
      logPartBackoff(record, parts: wrapped?.partNumbers ?? [])
      try? await repository.save(record)
      return
    }
    record.uploadRetryCount += 1
    record.status = .pending
    #if DEBUG
      ageFailureIfRequested(&record)
    #endif
    guard
      let (classification, delayIndex) = try? await decideFailure(
        cause, stage: stage, record: &record, generation: generation)
    else { return }
    if classification == .network {
      record.transfer.hadNetworkFailure = true
      if stage == .initiate || stage == .complete {
        record.transfer.retryRequestAfter = now().addingTimeInterval(
          retryScheduler.delay(for: delayIndex))
      }
    }
    if stage == .part {
      record.transfer.retryPartAfter =
        classification == .network && cause as? VideoPartUploadFailure != .cancelled
        ? now().addingTimeInterval(retryScheduler.delay(for: delayIndex)) : nil
    }
    guard isLiveRetryContext(recordID: recordID, generation: generation) else { return }
    do { try await repository.save(record) } catch { return }
    guard isLiveRetryContext(recordID: recordID, generation: generation) else { return }
    broadcast(.updated(record, progress: nil))

    await recover(
      classification, record: record,
      failure: wrapped ?? UploadStageFailure(stage: stage, cause: cause),
      generation: generation,
      delayIndex: delayIndex)
  }

  private func reportFailure(
    _ cause: any Error, at stage: UploadStage, wrapped: UploadStageFailure?,
    record: inout VideoAttachment
  ) {
    for code in wrapped?.partCodes ?? [] { reportUpload(code, record: &record) }
    if wrapped != nil || !(cause is VideoUploadError || cause is VideoExportFailure) {
      reportUpload(UploadFailureClassification.code(cause, stage: stage), record: &record)
    }
  }

  private func decideFailure(
    _ cause: any Error, stage: UploadStage, record: inout VideoAttachment, generation: Int
  )
    async throws -> (UploadFailureClassification, Int)
  {
    let recordID = record.id
    var classification = UploadFailureClassification.classify(cause, at: stage)
    let rejectedComplete = classification == .invalidParts || cause is VideoUploadCompleteConflict
    var delayIndex = record.uploadRetryCount
    if classification == .invalidParts {
      record.transfer.invalidPartsRetries += 1
      delayIndex = record.transfer.invalidPartsRetries
      if delayIndex > 3 {
        classification = .invalidSession
      } else {
        let delays = retryScheduler.backoffSeconds
        record.transfer.retryCompleteAfter = now().addingTimeInterval(
          delays[min(delayIndex, delays.count) - 1])
      }
    }
    if classification == .invalidSession {
      if activeUploads[recordID] == nil { await service.cancelParts(recordID: recordID) }
      guard isLiveRetryContext(recordID: recordID, generation: generation),
        await abandonRemoteSession(record: &record),
        isLiveRetryContext(recordID: recordID, generation: generation)
      else { throw CancellationError() }
      record.transfer.invalidPartsRetries = 0
      record.transfer.sessionPartSize = nil
      let completeRestarts = rejectedComplete ? record.transfer.completeSessionRestarts ?? 0 : 0
      if max(record.transfer.sessionRestarts, completeRestarts) >= 3 {
        classification = .actionable
      } else {
        record.transfer.completeSessionRestarts = rejectedComplete ? completeRestarts + 1 : nil
        record.transfer.sessionRestarts += 1
        reportUpload("video.upload.session_restart", record: &record)
      }
    }
    return (classification, delayIndex)
  }

  private func recover(
    _ classification: UploadFailureClassification, record: VideoAttachment,
    failure: UploadStageFailure,
    generation: Int, delayIndex: Int
  ) async {
    let recordID = record.id
    switch classification {
    case .actionable:
      await transitionToTerminalFailure(
        record, abandonsRemoteSession: false, generation: generation)
    case .invalidSession:
      let next = advanceUploadGeneration(recordID: recordID)
      guard let fresh = try? await persistUploadGeneration(next, recordID: recordID) else { return }
      if await service.isBackgroundWakeActive() {
        await continueDuringBackgroundWake(fresh)
      } else {
        startUploadTask(recordID: recordID, sourceURL: nil, previousGeneration: next)
      }
    case .network, .invalidParts:
      if failure.cause as? VideoPartUploadFailure == .cancelled,
        await !service.isBackgroundWakeActive()
      {
        await service.cancelParts(recordID: record.id)
        guard isLiveRetryContext(recordID: record.id, generation: generation) else { return }
        startUploadTask(recordID: record.id, sourceURL: nil, previousGeneration: generation)
      } else if record.transfer.retryPartAfter != nil && failure.stage == .part {
        await backOffParts(record, failure: failure, generation: generation)
      } else if failure.cause as? VideoPartUploadFailure == .cancelled {
        await continueDuringBackgroundWake(record)
      } else {
        if failure.stage == .initiate { await flushPendingRemoteCleanups() }
        let delays = retryScheduler.backoffSeconds
        await requestNetworkWake(
          for: record.studentID, after: delays[min(max(1, delayIndex), delays.count) - 1])
        scheduleRetry(
          record: record, firstFailureAt: record.firstUploadFailureAt ?? now(),
          networkState: .available, generation: generation, delayIndex: delayIndex)
      }
    }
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
      record.status != .uploaded, record.status != .failed, record.firstUploadFailureAt != nil,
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
    generation: Int
  ) async {
    guard
      var record = await prepareTerminalFailureRecord(
        staleRecord,
        abandonsRemoteSession: abandonsRemoteSession,
        generation: generation
      )
    else { return }
    record.status = .failed
    do {
      try await repository.save(record)
    } catch {
      return
    }
    guard isLiveRetryContext(recordID: record.id, generation: generation) else { return }
    broadcast(.updated(record, progress: nil))
    Analytics.shared.mediaUpload(
      .failed,
      context: .setLog,
      bytes: Int(clamping: record.sizeBytes)
    )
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
      record.status != .uploaded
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

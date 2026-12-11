import CoreModels
import Foundation
import Networking

extension VideoUploadManager {
  func handleUploadFailure(
    recordID: UUID, error: any Error, generation: Int,
    foregroundAtStart: UUID? = nil
  ) async {
    guard !Task.isCancelled, isLiveRetryContext(recordID: recordID, generation: generation),
      let record = try? await repository.fetch(id: recordID)
    else { return }
    guard !Task.isCancelled,
      isLiveRetryContext(recordID: recordID, generation: generation),
      !record.awaitsStudentLogin, record.status != .uploaded,
      record.status != .failed
    else { return }

    let wrapped = error as? UploadStageFailure
    let cause = wrapped?.cause ?? error
    if Self.requiresLogin(for: cause) {
      await pauseUntilLogin(record)
      return
    }
    let stage = wrapped?.stage ?? .part
    if UploadFailureClassification.isDiskFull(cause) {
      await transitionToTerminalFailure(
        record, abandonsRemoteSession: false, generation: generation,
        diskFullCode: UploadFailureClassification.code(cause, stage: stage))
      return
    }
    if UploadFailureClassification.classify(cause, at: stage) == .interrupted {
      await recoverInterruptedExport(
        record, generation: generation, foregroundAtStart: foregroundAtStart)
      return
    }
    await handleTransferFailure(
      record, cause: cause, stage: stage, wrapped: wrapped, generation: generation)
  }

  private func pauseUntilLogin(_ stored: VideoAttachment) async {
    var record = stored
    scheduledRetries.removeValue(forKey: record.id)?.cancel()
    scheduledRetryGenerations[record.id] = nil
    let generation = advanceUploadGeneration(recordID: record.id)
    record.uploadGeneration = generation
    record.awaitsStudentLogin = true
    record.status = .pending
    record.firstUploadFailureAt = nil
    do {
      try await repository.save(record)
    } catch {
      // Keep the persisted attempt recoverable at sign-in if storing the pause failed.
      if uploadGenerations[record.id] == generation {
        uploadGenerations[record.id] = stored.uploadGeneration
      }
      return
    }
    guard isLiveRetryContext(recordID: record.id, generation: generation) else { return }
    await service.cancelParts(recordID: record.id)
    guard isLiveRetryContext(recordID: record.id, generation: generation) else { return }
    broadcast(.updated(record, progress: nil))
  }

  private static func requiresLogin(for error: any Error) -> Bool {
    if error is SessionStateReaderError { return true }
    switch error as? APIError {
    case .accountSuspended, .authInvalid: return true
    default: return false
    }
  }

  private static let maximumExportInterruptions = 3

  private func recoverInterruptedExport(
    _ stored: VideoAttachment, generation: Int, foregroundAtStart: UUID?
  ) async {
    var record = stored
    let count = record.transfer.consecutiveExportInterruptions ?? 0
    guard count < Self.maximumExportInterruptions else {
      await transitionToTerminalFailure(
        record, abandonsRemoteSession: false, generation: generation)
      return
    }
    record.transfer.consecutiveExportInterruptions = count + 1
    record.status = .pending
    do { try await repository.save(record) } catch { return }
    guard isLiveRetryContext(recordID: record.id, generation: generation) else { return }
    broadcast(.updated(record, progress: nil))
    // Foreground recovery skips active writers. Consume a foreground event
    // that arrived while AVFoundation was still unwinding this attempt.
    if let resume = lastForegroundResume, resume.studentID == record.studentID,
      resume.token != foregroundAtStart
    {
      VideoUploadWakeContext.$schedulesBackgroundParts.withValue(false) {
        _ = startUploadTask(recordID: record.id, sourceURL: nil, previousGeneration: generation)
      }
    } else if !VideoUploadWakeContext.schedulesBackgroundParts,
      await VideoExportInterruption.isForeground
    {
      scheduleRetry(
        record: record, firstFailureAt: now(), networkState: .available, generation: generation,
        minimumDelay: max(1, retryScheduler.delay(for: count + 1)))
    }
  }

  private func handleTransferFailure(
    _ stored: VideoAttachment, cause: any Error, stage: UploadStage, wrapped: UploadStageFailure?,
    generation: Int
  ) async {
    var record = stored
    let recordID = record.id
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
    case .interrupted: return
    case .actionable:
      await transitionToTerminalFailure(
        record, abandonsRemoteSession: false, generation: generation)
    case .invalidSession:
      await restartInvalidSession(recordID: recordID)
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

  private func restartInvalidSession(recordID: UUID) async {
    let next = advanceUploadGeneration(recordID: recordID)
    guard let fresh = try? await persistUploadGeneration(next, recordID: recordID) else { return }
    if await service.isBackgroundWakeActive() {
      await continueDuringBackgroundWake(fresh)
    } else {
      startUploadTask(recordID: recordID, sourceURL: nil, previousGeneration: next)
    }
  }
}

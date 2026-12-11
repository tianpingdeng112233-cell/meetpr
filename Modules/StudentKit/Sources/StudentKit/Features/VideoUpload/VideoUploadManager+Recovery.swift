import Analytics
import CoreModels
import Foundation
import Networking

extension VideoUploadManager {
  func receiveBackgroundEvent(_ event: BackgroundVideoUploadEvent) async {
    switch event {
    case .recoveryWake(let studentID, let token):
      await resumeNetworkWake(studentID: studentID, token: token)
    case .part(let partEvent):
      await receiveBackgroundPartEvent(partEvent)
    case .sessionEventsFinished(let identifier, let completionToken):
      await finishBackgroundSessionEvents(
        identifier: identifier,
        completionToken: completionToken
      )
    }
  }

  private func receiveBackgroundPartEvent(_ event: BackgroundVideoPartEvent) async {
    let recordID = event.identifier.recordID
    guard let record = try? await repository.fetch(id: recordID),
      !record.awaitsStudentLogin,
      record.status != .uploaded,
      record.status != .failed
    else {
      BackgroundUploadCompletionRegistry.shared.acknowledgeEvent(event.completionToken)
      return
    }
    guard matchesPersistedUploadGeneration(event.identifier.generation, record: record) else {
      BackgroundUploadCompletionRegistry.shared.acknowledgeEvent(event.completionToken)
      return
    }
    let sessionIdentifier = event.completionToken.sessionIdentifier
    let hasPendingHandler = BackgroundUploadCompletionRegistry.shared.hasPendingHandler(
      identifier: sessionIdentifier
    )
    if event.hasPipelineContinuation, !hasPendingHandler {
      BackgroundUploadCompletionRegistry.shared.acknowledgeEvent(event.completionToken)
      return
    }

    var failure: VideoPartUploadFailure?
    switch event.result {
    case .success(let etag):
      do {
        guard let generation = event.identifier.generation else {
          throw CancellationError()
        }
        try await persist(
          part: VideoUploadedPart(partNumber: event.identifier.partNumber, etag: etag),
          recordID: recordID,
          generation: generation
        )
      } catch {
        failure = UploadFailureClassification.isDiskFull(error) ? .diskFull : .unknown
      }
    case .failure(let cause): failure = cause
    }
    var pending = restoredBackgroundRecords[sessionIdentifier, default: [:]]
    var restored = pending[recordID, default: RestoredBackgroundRecord()]
    restored.tokens.insert(event.completionToken)
    restored.generation = event.identifier.generation
    if let failure { restored.add(failure, part: event.identifier.partNumber) }
    pending[recordID] = restored
    restoredBackgroundRecords[sessionIdentifier] = pending
    if !hasPendingHandler, !drainingBackgroundSessionIdentifiers.contains(sessionIdentifier) {
      scheduleManualBackgroundEventDrain(identifier: sessionIdentifier)
    }
  }

  /// Drains only bounded work while iOS is waiting for its background-session
  /// completion handler. Completed transfers may call the quick backend
  /// `/complete`; incomplete transfers enqueue the next file-backed batch and
  /// return without awaiting network I/O.
  func continueDuringBackgroundWake(recordID: UUID) async {
    guard !removingRecordIDs.contains(recordID),
      let record = try? await repository.fetch(id: recordID),
      record.status != .uploaded,
      record.status != .failed
    else { return }
    await continueDuringBackgroundWake(record)
  }

  func continueDuringBackgroundWake(_ record: VideoAttachment) async {
    guard !record.awaitsStudentLogin, record.status != .uploaded,
      record.status != .failed,
      let initialGeneration = try? requireLiveSnapshotGeneration(from: record)
    else { return }
    guard await !holdsUploadBackoff(record) else { return }
    await drainBackgroundWake(record, initialGeneration: initialGeneration)
  }

  private func drainBackgroundWake(
    _ storedRecord: VideoAttachment,
    initialGeneration: Int
  ) async {
    let foregroundAtStart = lastForegroundResume?.token
    let recordID = storedRecord.id
    var record = storedRecord
    var wakeGeneration: Int?
    do {
      wakeGeneration = initialGeneration
      let prepared = try await prepareBackgroundWakeRecord(
        record,
        initialGeneration: initialGeneration
      )
      (record, wakeGeneration) = try await selectBackgroundRendition(
        prepared.record, generation: prepared.generation)
      let generation = wakeGeneration ?? prepared.generation
      wakeGeneration = generation
      let input = try backgroundWakeInput(for: record)
      try requireLiveWakeContext(recordID: recordID, generation: generation)
      let resolved = try await resolveBackgroundWakePlan(
        record: &record,
        partCount: input.partCount,
        generation: generation
      )
      try requireLiveWakeContext(recordID: recordID, generation: generation)
      let completedGeneration = try await executeBackgroundWakePlan(
        resolved,
        record: record,
        chunker: input.chunker,
        fileLocation: input.fileLocation,
        generation: generation
      )
      let liveGeneration = completedGeneration ?? generation
      wakeGeneration = liveGeneration
      try requireLiveWakeContext(
        recordID: recordID,
        generation: liveGeneration
      )
      if let completedGeneration {
        await reclaimUploadGeneration(completedGeneration, recordID: recordID)
      }
    } catch is CancellationError {
      return
    } catch {
      guard let wakeGeneration,
        wakeFailureContextIsLive(recordID: recordID, generation: wakeGeneration)
      else { return }
      await handleUploadFailure(
        recordID: recordID,
        error: error,
        generation: wakeGeneration, foregroundAtStart: foregroundAtStart
      )
    }
  }

  private func backgroundWakeInput(
    for record: VideoAttachment
  ) throws -> BackgroundUploadWakeInput {
    let fileLocation = transferURL(for: record)
    guard FileManager.default.fileExists(atPath: fileLocation.path) else {
      throw VideoUploadError.localFileMissing
    }
    let chunker = VideoFileChunker(partSizeBytes: partSize(for: record))
    return BackgroundUploadWakeInput(
      fileLocation: fileLocation,
      chunker: chunker,
      partCount: try chunker.partCount(totalBytes: record.sizeBytes)
    )
  }

  private func prepareBackgroundWakeRecord(
    _ storedRecord: VideoAttachment,
    initialGeneration: Int
  ) async throws -> (record: VideoAttachment, generation: Int) {
    let recordID = storedRecord.id
    try requireLiveWakeContext(recordID: recordID, generation: initialGeneration)
    let cancelledLegacyParts = await service.cancelLegacyParts(recordID: recordID)
    guard var record = try await repository.fetch(id: recordID),
      record.status != .uploaded, record.status != .failed
    else { throw CancellationError() }
    try requireLiveWakeContext(recordID: recordID, generation: initialGeneration)
    guard await !holdsUploadBackoff(record) else { throw CancellationError() }

    let generation =
      cancelledLegacyParts
      ? advanceUploadGeneration(recordID: record.id)
      : initialGeneration
    guard
      cancelledLegacyParts || record.uploadGeneration != generation
        || record.transfer.retryPartAfter != nil
    else {
      return (record, generation)
    }
    record.uploadGeneration = generation
    record.transfer.retryPartAfter = nil
    record.transfer.resetSpeedSample()
    try requireLiveWakeContext(recordID: record.id, generation: generation)
    try await repository.save(record)
    try requireLiveWakeContext(recordID: record.id, generation: generation)
    return (record, generation)
  }

  private func wakeFailureContextIsLive(recordID: UUID, generation: Int?) -> Bool {
    (try? requireLiveWakeContextIfPresent(recordID: recordID, generation: generation)) != nil
  }

  private func resolveBackgroundWakePlan(
    record: inout VideoAttachment,
    partCount: Int,
    generation: Int
  ) async throws -> BackgroundUploadWakePlanner.Decision {
    try requireLiveWakeContext(recordID: record.id, generation: generation)
    var pendingPartNumbers = await service.pendingPartNumbers(
      recordID: record.id,
      generation: generation
    )
    try requireLiveWakeContext(recordID: record.id, generation: generation)
    var decision = backgroundWakeDecision(record: record, pendingParts: pendingPartNumbers)
    guard decision == .prepareRemoteSession else { return decision }
    guard record.remoteAttachmentID == nil else {
      throw VideoUploadError.partURLCountMismatch(
        expected: partCount,
        received: record.uploadPartTargets.count
      )
    }
    // Never open a remote session for bytes an interrupted export left behind.
    guard hasTransferFile(record) else { throw VideoUploadError.localFileMissing }

    record.status = .uploading
    try requireLiveWakeContext(recordID: record.id, generation: generation)
    try await repository.save(record)
    try requireLiveWakeContext(recordID: record.id, generation: generation)
    record = try await initiate(
      record,
      partCount: partCount,
      wakeGeneration: generation
    )
    try requireLiveWakeContext(recordID: record.id, generation: generation)
    pendingPartNumbers = await service.pendingPartNumbers(
      recordID: record.id,
      generation: generation
    )
    try requireLiveWakeContext(recordID: record.id, generation: generation)
    decision = backgroundWakeDecision(record: record, pendingParts: pendingPartNumbers)
    return decision
  }

  private func backgroundWakeDecision(
    record: VideoAttachment,
    pendingParts: Set<Int>
  ) -> BackgroundUploadWakePlanner.Decision {
    BackgroundUploadWakePlanner().decision(
      partCount: record.uploadPartCount,
      targetPartNumbers: Set(record.uploadPartTargets.map(\.partNumber)),
      completedPartNumbers: Set(record.uploadedParts.map(\.partNumber)),
      pendingPartNumbers: pendingParts,
      maxConcurrentParts: concurrency(for: record)
    )
  }

  private func executeBackgroundWakePlan(
    _ decision: BackgroundUploadWakePlanner.Decision,
    record: VideoAttachment,
    chunker: VideoFileChunker,
    fileLocation: URL,
    generation: Int
  ) async throws -> Int? {
    try requireLiveWakeContext(recordID: record.id, generation: generation)
    switch decision {
    case .complete:
      let completedGeneration = try await completeDuringBackgroundWake(
        record,
        generation: generation
      )
      if let completedGeneration {
        try requireLiveWakeContext(recordID: record.id, generation: completedGeneration)
      }
      return completedGeneration
    case .scheduleParts(let partNumbers):
      guard hasTransferFile(record) else { throw VideoUploadError.localFileMissing }
      try await scheduleBackgroundParts(
        partNumbers,
        record: record,
        chunker: chunker,
        fileLocation: fileLocation,
        generation: generation
      )
      try requireLiveWakeContext(recordID: record.id, generation: generation)
      return nil
    case .waitForScheduledParts:
      return nil
    case .prepareRemoteSession:
      throw VideoUploadError.fileUnreadable
    }
  }

  private func completeDuringBackgroundWake(
    _ record: VideoAttachment,
    generation: Int
  ) async throws -> Int? {
    try requireLiveWakeContext(recordID: record.id, generation: generation)
    guard let remoteID = record.remoteAttachmentID else {
      throw VideoUploadError.fileUnreadable
    }
    let etags = record.uploadedParts
      .sorted { $0.partNumber < $1.partNumber }
      .map { UploadPartETagDTO(partNumber: $0.partNumber, etag: $0.etag) }
    return try await complete(
      record,
      remoteID: remoteID,
      etags: etags,
      wakeGeneration: generation
    )
  }

  private func scheduleBackgroundParts(
    _ partNumbers: [Int],
    record: VideoAttachment,
    chunker: VideoFileChunker,
    fileLocation: URL,
    generation: Int
  ) async throws {
    let targets = Dictionary(
      uniqueKeysWithValues: record.uploadPartTargets.map { ($0.partNumber, $0.url) }
    )
    let chunkDirectory = chunkDirectory(recordID: record.id)
    for partNumber in partNumbers {
      guard let latest = try await repository.fetch(id: record.id) else {
        throw CancellationError()
      }
      try requireLiveWakeContext(recordID: record.id, generation: generation)
      if await holdsUploadBackoff(latest) { return }
      try requireLiveWakeContext(recordID: record.id, generation: generation)
      guard let target = targets[partNumber] else {
        throw VideoUploadError.invalidPartURL(partNumber: partNumber)
      }
      try requireLiveWakeContext(recordID: record.id, generation: generation)
      let partFile = try chunker.writePart(
        partNumber: partNumber,
        from: fileLocation,
        to: chunkDirectory
      )
      try requireLiveWakeContext(recordID: record.id, generation: generation)
      do {
        #if DEBUG
          try faults.check(.part, id: record.id, part: partNumber)
          print("[122] schedule \(record.id) generation=\(generation) part=\(partNumber)")
        #endif
        try await service.schedulePart(
          to: target,
          from: partFile,
          identifier: VideoUploadPartIdentifier(
            recordID: record.id,
            partNumber: partNumber,
            generation: generation
          )
        )
      } catch {
        throw UploadStageFailure(
          stage: .part, cause: error, couldNotEnqueue: true, partNumbers: [partNumber])
      }
      try requireLiveWakeContext(recordID: record.id, generation: generation)
    }
  }

}

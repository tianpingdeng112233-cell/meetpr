import Analytics
import CoreModels
import Foundation
import Networking
import RepositoryContracts

extension VideoUploadManager {
  func run(recordID: UUID, sourceURL: URL?, generation: Int) async {
    let foregroundAtStart = lastForegroundResume?.token
    do {
      guard let stored = try await repository.fetch(id: recordID),
        stored.pendingDraftID == nil
      else { return }
      var record = try await persistUploadGeneration(generation, recordID: recordID)
      // Timer, network-wake and session restarts pass no source; an
      // uncommitted export must still be rebuilt from the retained original.
      let sourceURL =
        sourceURL ?? (hasTransferFile(record) ? nil : retainedSourceURL(recordID: recordID))
      if let sourceURL {
        record = try await invalidatePriorExport(record, generation: generation)
        record = try await export(record, from: sourceURL)
      }
      record = try await prepareRendition(record, generation: generation)
      if VideoUploadWakeContext.schedulesBackgroundParts {
        await continueDuringBackgroundWake(record)
        return
      }
      if let completedGeneration = try await uploadChoosingTier(record, generation: generation) {
        await reclaimUploadGeneration(completedGeneration, recordID: recordID)
      }
    } catch is CancellationError {
      // remove() owns exported-file and part-file cleanup.
    } catch is BackgroundUploadPipelineDeferred {
      // The background-session event consumer persisted this ETag and owns
      // scheduling the next bounded batch during the current wake window.
    } catch {
      await handleUploadFailure(
        recordID: recordID, error: error, generation: generation,
        foregroundAtStart: foregroundAtStart)
    }
  }

  private func export(
    _ record: VideoAttachment,
    from sourceURL: URL
  ) async throws -> VideoAttachment {
    do {
      try FileManager.default.createDirectory(at: filesDirectory, withIntermediateDirectories: true)
    } catch {
      throw metadataFailure(.directory, cause: error)
    }
    let destination = fileURL(for: record)
    let duration: Double
    do {
      duration = try await exporter.durationSeconds(of: sourceURL)
    } catch {
      throw metadataFailure(.duration, cause: error)
    }
    do {
      try await exporter.exportForUpload(from: sourceURL, to: destination)
      VideoLocationRedactor.redact(at: destination)
    } catch {
      exportDiagnostics.report(.export, error: error)
      try? FileManager.default.removeItem(at: destination)
      try Task.checkCancellation()
      if UploadFailureClassification.isDiskFull(error) { throw error }
      if error is CancellationError || VideoExportInterruption.matches(error) {
        throw VideoExportInterruption()
      }
      throw (error as? VideoExportFailure)?.uploadError ?? (error as? VideoUploadError)
        ?? VideoUploadError.exportFailed("Video export failed")
    }

    try Task.checkCancellation()
    guard try await repository.fetch(id: record.id) != nil else {
      try? FileManager.default.removeItem(at: destination)
      throw CancellationError()
    }
    var exported = record
    exported.transfer.consecutiveExportInterruptions = nil
    exported.durationSeconds = duration
    do {
      exported.sizeBytes = try Self.fileSize(at: destination)
    } catch {
      throw metadataFailure(.outputSize, cause: error)
    }
    try await repository.save(exported)
    broadcast(.updated(exported, progress: nil))
    return exported
  }

  private func metadataFailure(_ step: VideoExportStep, cause: any Error) -> any Error {
    let failure = VideoExportFailure(step: step, cause: cause)
    exportDiagnostics.report(.export, error: failure)
    if Task.isCancelled { return CancellationError() }
    if UploadFailureClassification.isDiskFull(cause) { return cause }
    if cause is CancellationError || VideoExportInterruption.matches(cause) {
      return VideoExportInterruption()
    }
    return failure.uploadError
  }

  func upload(_ record: VideoAttachment, generation: Int) async throws -> Int? {
    let fileLocation = transferURL(for: record)
    try requireUploadableFile(record, at: fileLocation)

    var uploading = record
    uploading.transfer.retryRequestAfter = nil
    uploading.transfer.retryPartAfter = nil
    uploading.status = .uploading
    try await repository.save(uploading)
    broadcast(.updated(uploading, progress: nil))
    mediaStage(.started, uploading)

    if let remoteID = uploading.remoteAttachmentID, uploading.uploadPartCount > 0,
      uploading.uploadedParts.count == uploading.uploadPartCount
    {
      let parts = uploading.uploadedParts.sorted { $0.partNumber < $1.partNumber }
        .map { UploadPartETagDTO(partNumber: $0.partNumber, etag: $0.etag) }
      return try await complete(
        uploading, remoteID: remoteID, etags: parts, wakeGeneration: generation)
    }
    let chunker = VideoFileChunker(partSizeBytes: partSize(for: uploading))
    let partCount = try chunker.partCount(totalBytes: uploading.sizeBytes)
    try requireCurrentUploadGeneration(generation, recordID: uploading.id)
    try writeParts(chunker, fileLocation, chunkDirectory(recordID: uploading.id))

    if uploading.remoteAttachmentID == nil
      || uploading.uploadPartTargets.count != partCount
      || uploading.uploadPartCount != partCount
    {
      if uploading.remoteAttachmentID != nil {
        throw UploadStageFailure(stage: .part, cause: VideoUploadError.remoteTerminalState)
      }
      await flushPendingRemoteCleanups()
      uploading = try await initiate(uploading, partCount: partCount, wakeGeneration: generation)
    }

    guard let remoteID = uploading.remoteAttachmentID else {
      throw VideoUploadError.fileUnreadable
    }
    #if DEBUG
      logSession(remoteID, record: uploading)
    #endif
    let etags = try await uploadParts(
      record: uploading,
      chunker: chunker,
      generation: generation
    )
    return try await complete(
      uploading, remoteID: remoteID, etags: etags, wakeGeneration: generation)
  }

  /// Only a committed export (or a session whose parts are all on the server) may upload.
  private func requireUploadableFile(_ record: VideoAttachment, at location: URL) throws {
    guard
      Self.hasConfirmedAllParts(record)
        || (record.sizeBytes > 0 && Self.existingFileSize(location) == record.sizeBytes)
    else { throw VideoUploadError.localFileMissing }
  }

  func initiate(
    _ record: VideoAttachment,
    partCount: Int,
    wakeGeneration: Int? = nil
  ) async throws -> VideoAttachment {
    try Task.checkCancellation()
    try requireLiveWakeContextIfPresent(recordID: record.id, generation: wakeGeneration)
    let response: InitiateUploadResponseDTO
    do {
      #if DEBUG
        try faults.check(.initiate, id: record.id)
        print("[122] initiate \(record.id) parts=\(partCount) partSize=\(partSize(for: record))")
      #endif
      response = try await service.initiate(
        InitiateUploadRequestDTO(
          kind: .setVideo,
          contentType: record.contentType,
          sizeBytes: record.sizeBytes,
          partCount: partCount,
          filename: "setlog-\(record.setLogID.uuidString)-\(record.id.uuidString).mp4",
          setLogID: record.setLogID
        )
      )
    } catch {
      try requireLiveWakeContextIfPresent(recordID: record.id, generation: wakeGeneration)
      throw UploadStageFailure(stage: .initiate, cause: error)
    }
    var initiated = record
    initiated.transfer.retryRequestAfter = nil
    let sessionSize = partSize(for: record)
    initiated.remoteAttachmentID = response.attachmentID
    do {
      try requireLiveWakeContextIfPresent(recordID: record.id, generation: wakeGeneration)
      let partURLs = try Self.partURLMap(from: response.partURLs, expectedCount: partCount)
      initiated.transfer.sampleStartedAt = now()
      initiated.transfer.sampleBytes = 0
      initiated.transfer.sessionPartSize = sessionSize
      initiated.uploadPartCount = partCount
      initiated.uploadPartTargets = partURLs.map { partNumber, url in
        VideoUploadPartTarget(partNumber: partNumber, url: url)
      }.sorted { $0.partNumber < $1.partNumber }
      initiated.uploadedParts = []
      try requireLiveWakeContextIfPresent(recordID: record.id, generation: wakeGeneration)
      try await repository.save(initiated)
    } catch {
      _ = await abandonRemoteSession(record: &initiated)
      throw error
    }
    try requireLiveWakeContextIfPresent(recordID: record.id, generation: wakeGeneration)
    broadcast(.updated(initiated, progress: nil))
    return initiated
  }

  func complete(
    _ record: VideoAttachment,
    remoteID: UUID,
    etags: [UploadPartETagDTO],
    wakeGeneration: Int? = nil
  ) async throws -> Int? {
    try requireLiveWakeContextIfPresent(recordID: record.id, generation: wakeGeneration)
    if let deadline = record.transfer.retryCompleteAfter,
      let generation = wakeGeneration, deadline > now()
    {
      let remaining = deadline.timeIntervalSince(now())
      await requestNetworkWake(for: record.studentID, after: remaining)
      scheduleRetry(
        record: record, firstFailureAt: record.firstUploadFailureAt ?? now(),
        networkState: .available, generation: generation, minimumDelay: remaining)
      return nil
    }
    #if MEETPR_VBT
      let original =
        BarSpeedSet.retainsOriginal(record, now: now())
        ? retainedSourceURL(recordID: record.id) : nil
    #endif
    try await sendComplete(recordID: record.id, remoteID: remoteID, etags: etags)
    try requireLiveWakeContextIfPresent(recordID: record.id, generation: wakeGeneration)
    guard var uploaded = try await repository.fetch(id: record.id) else { return nil }
    try requireLiveWakeContextIfPresent(recordID: record.id, generation: wakeGeneration)
    uploaded.status = .uploaded
    uploaded.uploadedAt = now()
    uploaded.uploadPartTargets = []
    uploaded.uploadedParts = []
    uploaded.uploadPartCount = 0
    uploaded.uploadRetryCount = 0
    uploaded.transfer.retryRequestAfter = nil
    uploaded.transfer.retryPartAfter = nil
    uploaded.transfer.retryCompleteAfter = nil
    uploaded.firstUploadFailureAt = nil
    #if MEETPR_VBT
      // The original serves both playback and same-day analysis. Record it as the local
      // file in the same write, so no later launch can mistake it for a leftover.
      if let original { uploaded.localFileName = original.lastPathComponent }
    #endif
    try requireLiveWakeContextIfPresent(recordID: record.id, generation: wakeGeneration)
    try await repository.save(uploaded)
    try requireLiveWakeContextIfPresent(recordID: record.id, generation: wakeGeneration)
    delivery("linked", uploaded)
    broadcast(.updated(uploaded, progress: nil))
    _ = await removeLocalFileOrPersistCleanupIntent(at: lowURL(for: record))
    #if MEETPR_VBT
      await finishBarSpeedDelivery(uploaded, remoteID: remoteID)
    #else
      _ = await removeRetainedSourceFilesOrPersistCleanupIntent(recordID: record.id)
    #endif
    try requireLiveWakeContextIfPresent(recordID: record.id, generation: wakeGeneration)
    mediaStage(.succeeded, uploaded)
    // Remote completion and the local terminal state are authoritative. Chunk
    // deletion is best-effort after that commit; its durable intent and launch
    // sweep recover an interruption without replaying the remote transition.
    let cleanup = await removeChunkFiles(recordID: record.id)
    try requireLiveWakeContext(recordID: record.id, generation: cleanup.generation)
    await completionRecovery?(self)
    return cleanup.generation
  }

  private func sendComplete(recordID: UUID, remoteID: UUID, etags: [UploadPartETagDTO]) async throws
  {
    do {
      #if DEBUG
        print("[122] complete \(remoteID) parts=\(etags.map(\.partNumber))")
        try faults.check(.complete, id: recordID)
      #endif
      _ = try await service.complete(attachmentID: remoteID, parts: etags)
    } catch let conflict as VideoUploadCompleteConflict {
      try acceptCompleteConflict(conflict)
    } catch APIError.httpStatus(let statusCode, let data) where statusCode == 409 {
      try acceptCompleteConflict(
        VideoUploadCompleteConflict(apiError: .httpStatus(statusCode, data)))
    } catch {
      throw UploadStageFailure(stage: .complete, cause: error)
    }

  }

  private func acceptCompleteConflict(_ conflict: VideoUploadCompleteConflict) throws {
    switch conflict.status {
    case .ready: return
    case .aborted, .failed, .uploading, .completing, nil:
      throw UploadStageFailure(stage: .complete, cause: conflict)
    }
  }

  func persist(part: VideoUploadedPart, recordID: UUID, generation: Int) async throws {
    guard try await repository.fetch(id: recordID) != nil else {
      throw CancellationError()
    }
    try requireLiveWakeContext(recordID: recordID, generation: generation)
    guard
      let latest = try await repository.persistUploadedPart(
        part,
        recordID: recordID,
        expectedUploadGeneration: generation
      )
    else { throw CancellationError() }
    try requireLiveWakeContext(recordID: recordID, generation: generation)
    let progress = latest.uploadFraction(partSize: partSize(for: latest))
    broadcast(.updated(latest, progress: progress))
  }

  static func partURLMap(
    from dtos: [UploadPartURLDTO],
    expectedCount: Int
  ) throws -> [Int: URL] {
    guard dtos.count == expectedCount else {
      throw VideoUploadError.partURLCountMismatch(expected: expectedCount, received: dtos.count)
    }
    var map: [Int: URL] = [:]
    for dto in dtos {
      guard let url = URL(string: dto.url) else {
        throw VideoUploadError.invalidPartURL(partNumber: dto.partNumber)
      }
      guard (1...expectedCount).contains(dto.partNumber), map[dto.partNumber] == nil else {
        throw VideoUploadError.invalidPartURL(partNumber: dto.partNumber)
      }
      map[dto.partNumber] = url
    }
    return map
  }

  static func fileSize(at url: URL) throws -> Int64 {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    guard let size = attributes[.size] as? Int64, size > 0 else {
      throw VideoUploadError.emptyFile
    }
    return size
  }
}

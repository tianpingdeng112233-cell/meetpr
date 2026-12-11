import CoreModels
import Foundation
import Networking

private enum PartEvent {
  case response(VideoUploadPartTarget, Result<String, any Error>)
  case sample

  static func tick() async throws -> Self {
    try await Task.sleep(for: .seconds(VideoUploadTier.sampleInterval))
    return .sample
  }
}

private struct PartBatchFailures {
  var errors: [(part: Int, cause: any Error)] = []
  var isEmpty: Bool { errors.isEmpty }

  mutating func append(_ error: any Error, part: Int) { errors.append((part, error)) }

  func checkResult() throws {
    guard let first = errors.first else { return }
    if let deferred = errors.first(where: {
      $0.cause is BackgroundUploadPipelineDeferred || $0.cause is CancellationError
    }) {
      throw deferred.cause
    }
    let primary =
      errors.first { UploadFailureClassification.classify($0.cause, at: .part) == .actionable }
      ?? first
    throw UploadStageFailure(
      stage: .part, cause: primary.cause,
      partNumbers: errors.map(\.part),
      partCodes: Set(errors.map { UploadFailureClassification.code($0.cause, stage: .part) }))
  }
}

private struct SlowTransferDetected: Error {}

extension VideoUploadManager {
  func uploadParts(
    record: VideoAttachment, chunker: VideoFileChunker, generation: Int
  ) async throws -> [UploadPartETagDTO] {
    let completed = Set(record.uploadedParts.map(\.partNumber))
    let targets = record.uploadPartTargets.filter { !completed.contains($0.partNumber) }
    try await withThrowingTaskGroup(of: PartEvent.self) { group in
      try await transfer(
        targets, record: record, chunker: chunker,
        generation: generation, group: &group)
    }
    guard let latest = try await repository.fetch(id: record.id),
      latest.uploadedParts.count == latest.uploadPartCount
    else { throw VideoUploadError.fileUnreadable }
    return latest.uploadedParts.sorted { $0.partNumber < $1.partNumber }
      .map { UploadPartETagDTO(partNumber: $0.partNumber, etag: $0.etag) }
  }

  private func transfer(
    _ targets: [VideoUploadPartTarget], record: VideoAttachment, chunker: VideoFileChunker,
    generation: Int, group: inout ThrowingTaskGroup<PartEvent, any Error>
  ) async throws {
    var iterator = targets.makeIterator()
    var outstanding = targets.count
    var failures = PartBatchFailures()
    var sample = (bytes: record.sentBytes(partSize: chunker.partSizeBytes), time: now())
    let directory = chunkDirectory(recordID: record.id)
    func submit(_ target: VideoUploadPartTarget?) {
      guard let target else { return }
      let file = chunker.partFileURL(partNumber: target.partNumber, in: directory)
      group.addTask {
        await self.partEvent(target, recordID: record.id, file: file, generation: generation)
      }
    }
    for _ in 0..<min(concurrency(for: record), targets.count) { submit(iterator.next()) }
    if !record.transfer.usesLowRendition && !record.transfer.lowUnavailable && !targets.isEmpty {
      group.addTask { try await PartEvent.tick() }
    }

    while outstanding > 0, let event = try await group.next() {
      try requireLiveWakeContext(recordID: record.id, generation: generation)
      switch event {
      case .sample:
        if failures.isEmpty {
          sample = try await checkSpeed(
            record, generation: generation, chunker: chunker, previous: sample)
          group.addTask { try await PartEvent.tick() }
        }
      case .response(let target, .success(let etag)):
        try await persist(
          part: VideoUploadedPart(partNumber: target.partNumber, etag: etag), recordID: record.id,
          generation: generation)
        outstanding -= 1
        if failures.isEmpty { submit(iterator.next()) }
      case .response(let target, .failure(let error)):
        try await cancelExpiredParts(error, recordID: record.id)
        outstanding -= Array(iterator).count + 1
        iterator = [].makeIterator()
        failures.append(error, part: target.partNumber)
      }
    }
    group.cancelAll()
    try failures.checkResult()
  }

  private func cancelExpiredParts(_ error: any Error, recordID: UUID) async throws {
    if UploadFailureClassification.classify(error, at: .part) == .invalidSession {
      await service.cancelParts(recordID: recordID)
      throw error
    }
  }

  private func partEvent(
    _ target: VideoUploadPartTarget, recordID: UUID, file: URL, generation: Int
  ) async -> PartEvent {
    do {
      return .response(
        target,
        .success(try await sendPart(target, recordID: recordID, file: file, generation: generation))
      )
    } catch { return .response(target, .failure(error)) }
  }

  private func checkSpeed(
    _ record: VideoAttachment, generation: Int, chunker: VideoFileChunker,
    previous: (bytes: Int64, time: Date)
  ) async throws -> (bytes: Int64, time: Date) {
    let (_, bytes) = try await transferProgress(
      record: record, generation: generation, chunker: chunker)
    let date = now()
    if VideoUploadTier.shouldSwitch(
      sent: bytes - previous.bytes, elapsed: sampleElapsed(since: previous.time, at: date) ?? 0,
      remaining: record.sizeBytes - bytes)
    {
      await service.cancelParts(recordID: record.id)
      throw SlowTransferDetected()
    }
    return (bytes, date)
  }

  private func sendPart(_ target: VideoUploadPartTarget, recordID: UUID, file: URL, generation: Int)
    async throws -> String
  {
    try requireLiveWakeContext(recordID: recordID, generation: generation)
    #if DEBUG
      try faults.check(.part, id: recordID, part: target.partNumber)
      if faults.slow { try await Task.sleep(for: .seconds(20)) }
      print("[122] PUT \(recordID) generation=\(generation) part=\(target.partNumber)")
    #endif
    return try await service.uploadPart(
      to: target.url, from: file,
      identifier: VideoUploadPartIdentifier(
        recordID: recordID, partNumber: target.partNumber, generation: generation))
  }

  func transferProgress(record: VideoAttachment, generation: Int, chunker: VideoFileChunker)
    async throws -> (VideoAttachment, Int64)
  {
    let reporter = service as? any VideoUploadByteReporting
    let bytes = await reporter?.sentBytesByPart(recordID: record.id, generation: generation) ?? [:]
    guard let latest = try await repository.fetch(id: record.id) else { throw CancellationError() }
    try requireLiveWakeContext(recordID: record.id, generation: generation)
    #if DEBUG
      if faults.slow { return (latest, min(latest.sizeBytes, 187_500)) }
    #endif
    return (latest, latest.sentBytes(partSize: chunker.partSizeBytes, sentBytes: bytes))
  }

  func uploadChoosingTier(_ record: VideoAttachment, generation: Int) async throws -> Int? {
    let foregroundAtStart = lastForegroundResume?.token
    do {
      return try await upload(record, generation: generation)
    } catch is SlowTransferDetected {
      guard var latest = try await repository.fetch(id: record.id) else {
        throw CancellationError()
      }
      try requireLiveWakeContext(recordID: record.id, generation: generation)
      let detectedAt = now()
      latest.transfer.weakNetworkDetectedAt = detectedAt
      rememberWeakNetwork(detectedAt, for: latest.studentID)
      let nextGeneration = advanceUploadGeneration(recordID: record.id)
      latest.uploadGeneration = nextGeneration
      do {
        try await repository.save(latest)
        let selected = try await switchRendition(latest, generation: nextGeneration)
        return try await upload(selected, generation: nextGeneration)
      } catch {
        await handleUploadFailure(
          recordID: record.id, error: error, generation: nextGeneration,
          foregroundAtStart: foregroundAtStart)
        return nil
      }
    }
  }
}

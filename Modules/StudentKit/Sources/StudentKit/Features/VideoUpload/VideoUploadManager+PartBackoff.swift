import CoreModels
import Foundation

/// The system can hold a file-backed PUT across suspension. Services without a
/// background session (demo and tests) use the same deadline in the manager.
protocol DeferredVideoPartScheduling: Sendable {
  func scheduleDeferredPart(
    to url: URL, from file: URL, identifier: VideoUploadPartIdentifier, notBefore: Date
  ) throws
  func cancelDeferredPart(recordID: UUID, generation: Int) async
}

extension VideoUploadManager {
  func logPartBackoff(_ record: VideoAttachment, parts: [Int]) {
    #if DEBUG
      guard let deadline = record.transfer.retryPartAfter else { return }
      let wait = Int(ceil(max(0, deadline.timeIntervalSince(now()))))
      for part in parts {
        print("[122] part-backoff \(record.id) part=\(part) wait=\(wait)")
      }
    #endif
  }

  func backOffParts(_ record: VideoAttachment, failure: UploadStageFailure, generation: Int) async {
    guard let deadline = record.transfer.retryPartAfter else { return }
    logPartBackoff(record, parts: failure.partNumbers)
    let remaining = max(0, deadline.timeIntervalSince(now()))
    if let scheduler = service as? any DeferredVideoPartScheduling,
      !failure.couldNotEnqueue, !injectsPartFailures,
      let number = failure.partNumbers.first,
      let target = record.uploadPartTargets.first(where: { $0.partNumber == number })
    {
      let file = VideoFileChunker(partSizeBytes: partSize(for: record))
        .partFileURL(partNumber: number, in: chunkDirectory(recordID: record.id))
      do {
        try scheduler.scheduleDeferredPart(
          to: target.url, from: file,
          identifier: VideoUploadPartIdentifier(
            recordID: record.id, partNumber: number, generation: generation),
          notBefore: Date().addingTimeInterval(remaining))
        scheduledRetryGenerations[record.id] = generation
        return
      } catch {
        // An unavailable chunk is regenerated or classified by normal recovery.
      }
    }
    scheduleRetry(
      record: record, firstFailureAt: record.firstUploadFailureAt ?? now(),
      networkState: .available, generation: generation, minimumDelay: remaining)
    await requestNetworkWake(for: record.studentID, after: remaining)
  }

  private var injectsPartFailures: Bool {
    #if DEBUG
      faults.injectsPartFailures
    #else
      false
    #endif
  }

  func shouldResumeBackgroundParts(recordID: UUID, generation: Int) async -> Bool {
    if await service.isBackgroundWakeActive() { return true }
    return await !service.pendingPartNumbers(recordID: recordID, generation: generation).isEmpty
  }

  func holdsUploadBackoff(_ record: VideoAttachment) async -> Bool {
    guard let deadline = record.transfer.retryDeadline, deadline > now() else { return false }
    // Another attachment can trigger a wake for the same account before this
    // one's fallback alarm. Keep the later alarm armed even after a relaunch.
    if scheduledRetries[record.id] != nil || scheduledRetryGenerations[record.id] == nil {
      await requestNetworkWake(for: record.studentID, after: deadline.timeIntervalSince(now()))
    }
    return true
  }

  func resumePartBackoffEarly(_ stored: VideoAttachment, generation: Int) async {
    var record = stored
    record.transfer.retryPartAfter = nil
    record.transfer.resetSpeedSample()
    do {
      try requireLiveWakeContext(recordID: record.id, generation: generation)
      try await repository.save(record)
      try requireLiveWakeContext(recordID: record.id, generation: generation)
      if let scheduler = service as? any DeferredVideoPartScheduling, !injectsPartFailures {
        await scheduler.cancelDeferredPart(recordID: record.id, generation: generation)
        try requireLiveWakeContext(recordID: record.id, generation: generation)
        await continueDuringBackgroundWake(record)
      } else {
        scheduleRetry(
          record: record, firstFailureAt: record.firstUploadFailureAt ?? now(),
          networkState: .restored, generation: generation)
      }
    } catch { return }
  }
}

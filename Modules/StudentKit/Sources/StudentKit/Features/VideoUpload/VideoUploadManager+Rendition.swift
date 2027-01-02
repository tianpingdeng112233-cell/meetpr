import CoreModels
import Foundation

extension VideoUploadManager {
  func usesWeakNetworkParts(for record: VideoAttachment) -> Bool {
    let transfer = record.transfer
    if transfer.usesLowRendition { return true }
    if let weak = transfer.sessionUsesWeakNetwork { return weak }
    if let size = transfer.sessionPartSize { return size < configuration.partSizeBytes }
    // A failure changes the next session, never one already opened at normal speed.
    return record.remoteAttachmentID == nil && transfer.hadNetworkFailure
  }

  func partSize(for record: VideoAttachment) -> Int {
    if let size = record.transfer.sessionPartSize { return size }
    guard record.remoteAttachmentID == nil, usesWeakNetworkParts(for: record) else {
      return configuration.partSizeBytes
    }
    // Round up to whole MiB so even a weak transfer fits the 200-part contract.
    let unit = 1_048_576
    let bytesPerStep = Int64(200 * unit)
    let steps = (max(1, record.sizeBytes) - 1) / bytesPerStep + 1
    return steps == 1 ? min(unit, configuration.partSizeBytes) : Int(steps) * unit
  }

  func concurrency(for record: VideoAttachment) -> Int {
    if usesWeakNetworkParts(for: record) { return 1 }
    #if DEBUG
      if faults.stopAfter != nil { return 1 }
    #endif
    return configuration.maxConcurrentParts
  }

  func lowURL(for record: VideoAttachment) -> URL {
    filesDirectory.appending(path: "\(record.id.uuidString).low.mp4")
  }

  func transferURL(for record: VideoAttachment) -> URL {
    record.transfer.usesLowRendition ? lowURL(for: record) : fileURL(for: record)
  }

  func reportUpload(_ code: String, record: inout VideoAttachment) {
    guard record.transfer.reportedCodes.insert(code).inserted else { return }
    exportDiagnostics.upload(code)
    #if DEBUG
      print("[122] \(record.id) \(code)")
    #endif
  }

  func prepareRendition(_ record: VideoAttachment, generation: Int) async throws -> VideoAttachment
  {
    if record.transfer.usesLowRendition,
      !FileManager.default.fileExists(atPath: lowURL(for: record).path)
    {
      return try await regenerateMissingRendition(record, generation: generation)
    }
    guard !record.transfer.usesLowRendition, !record.transfer.lowUnavailable,
      record.remoteAttachmentID == nil
    else { return record }
    let records = try await repository.fetchAll(studentID: record.studentID)
    try requireLiveWakeContext(recordID: record.id, generation: generation)
    let marker = try? Data(contentsOf: weakNetworkMarker(studentID: record.studentID))
    let saved = marker.flatMap { try? JSONDecoder().decode(Date.self, from: $0) }
    let recent = (records.compactMap(\.transfer.weakNetworkDetectedAt) + [saved].compactMap { $0 })
      .max()
    var useLow = VideoUploadTier.startsLow(lastWeak: recent, now: now())
    #if DEBUG
      useLow = useLow || faults.startsLow
    #endif
    guard useLow else { return record }
    return try await switchRendition(record, generation: generation)
  }

  private func regenerateMissingRendition(_ stored: VideoAttachment, generation: Int) async throws
    -> VideoAttachment
  {
    var record = stored
    guard let size = try? fileURL(for: record).resourceValues(forKeys: [.fileSizeKey]).fileSize,
      size > 0
    else {
      throw VideoUploadError.localFileMissing
    }
    await service.cancelParts(recordID: record.id)
    try requireLiveWakeContext(recordID: record.id, generation: generation)
    guard await abandonRemoteSession(record: &record) else { throw URLError(.cannotConnectToHost) }
    try requireLiveWakeContext(recordID: record.id, generation: generation)
    record.transfer.usesLowRendition = false
    record.sizeBytes = Int64(size)
    try await repository.save(record)
    return try await switchRendition(record, generation: generation)
  }

  private func weakNetworkMarker(studentID: UUID) -> URL {
    filesDirectory.appending(path: "last-weak-\(studentID.uuidString).json")
  }

  func rememberWeakNetwork(_ date: Date, for studentID: UUID) {
    try? JSONEncoder().encode(date).write(
      to: weakNetworkMarker(studentID: studentID), options: .atomic)
  }

  /// The exporter creates its MP4 before the byte count is committed, so a file
  /// left by an interrupted export must not be uploaded as a finished video.
  func hasTransferFile(_ record: VideoAttachment) -> Bool {
    // Every part is already on the server; only `complete` remains.
    if Self.hasConfirmedAllParts(record) { return true }
    guard record.sizeBytes > 0 else { return false }
    if Self.existingFileSize(transferURL(for: record)) == record.sizeBytes { return true }
    // A lost low rendition is rebuilt from the committed normal export.
    return record.transfer.usesLowRendition
      && Self.existingFileSize(lowURL(for: record)) == nil
      && (Self.existingFileSize(fileURL(for: record)) ?? 0) > 0
  }

  static func hasConfirmedAllParts(_ record: VideoAttachment) -> Bool {
    record.remoteAttachmentID != nil && record.uploadPartCount > 0
      && record.uploadedParts.count == record.uploadPartCount
  }

  static func existingFileSize(_ url: URL) -> Int64? {
    (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
  }

  /// Remote parts, ETags and the low rendition all belong to the previous
  /// encoded bytes; a fresh export from the retained source must not reuse them.
  func invalidatePriorExport(_ stored: VideoAttachment, generation: Int) async throws
    -> VideoAttachment
  {
    var record = stored
    guard
      record.remoteAttachmentID != nil || record.sizeBytes > 0
        || record.transfer.usesLowRendition
    else { return record }
    guard await abandonRemoteSession(record: &record) else { throw URLError(.cannotConnectToHost) }
    try requireLiveWakeContext(recordID: record.id, generation: generation)
    try? FileManager.default.removeItem(at: lowURL(for: record))
    record.sizeBytes = 0
    record.transfer.usesLowRendition = false
    record.transfer.lowUnavailable = false
    try await repository.save(record)
    try requireLiveWakeContext(recordID: record.id, generation: generation)
    return record
  }

  func sampleElapsed(since start: Date?, at end: Date) -> TimeInterval? {
    guard let start, start >= (lastNetworkChangeAt ?? .distantPast) else { return nil }
    return end.timeIntervalSince(start)
  }

  func selectBackgroundRendition(_ stored: VideoAttachment, generation: Int)
    async throws -> (VideoAttachment, Int)
  {
    var record = try await prepareRendition(stored, generation: generation)
    guard !record.transfer.usesLowRendition, !record.transfer.lowUnavailable,
      record.uploadedParts.count < record.uploadPartCount || record.remoteAttachmentID == nil
    else { return (record, generation) }
    let bytes: Int64
    (record, bytes) = try await transferProgress(
      record: record, generation: generation,
      chunker: VideoFileChunker(partSizeBytes: partSize(for: record)))
    let date = now()
    let window = sampleElapsed(since: record.transfer.sampleStartedAt, at: date)
    if let window, (0..<VideoUploadTier.sampleInterval).contains(window) {
      return (record, generation)
    }
    let previous = record.transfer.sampleBytes ?? bytes
    record.transfer.sampleStartedAt = date
    record.transfer.sampleBytes = bytes
    if VideoUploadTier.shouldSwitch(
      sent: bytes - previous, elapsed: window ?? 0,
      remaining: record.sizeBytes - bytes)
    {
      await service.cancelParts(recordID: record.id)
      try requireLiveWakeContext(recordID: record.id, generation: generation)
      let next = advanceUploadGeneration(recordID: record.id)
      record.uploadGeneration = next
      record.transfer.weakNetworkDetectedAt = date
      rememberWeakNetwork(date, for: record.studentID)
      let foregroundAtStart = lastForegroundResume?.token
      do {
        try await repository.save(record)
        return (try await switchRendition(record, generation: next), next)
      } catch is CancellationError { throw CancellationError() } catch {
        // The outer wake still owns the old generation until this call returns.
        await handleUploadFailure(
          recordID: record.id, error: error, generation: next, foregroundAtStart: foregroundAtStart)
        throw CancellationError()
      }
    }
    try await repository.save(record)
    return (record, generation)
  }

  func switchRendition(_ stored: VideoAttachment, generation: Int) async throws -> VideoAttachment {
    var record = stored
    try requireLiveWakeContext(recordID: record.id, generation: generation)
    let size: Int64
    do {
      #if DEBUG
        try faults.checkExport()
      #endif
      try await lowExporter.exportForUpload(
        from: fileURL(for: record), to: lowURL(for: record))
      VideoLocationRedactor.redact(at: lowURL(for: record))
      size = try Self.fileSize(at: lowURL(for: record))
    } catch {
      try Task.checkCancellation()
      try requireLiveWakeContext(recordID: record.id, generation: generation)
      // The normal rendition and its session remain valid until the low export succeeds.
      if error is CancellationError || VideoExportInterruption.matches(error)
        || UploadFailureClassification.isDiskFull(error)
      {
        return record
      }
      record.transfer.lowUnavailable = true
      reportUpload(
        error is LowVideoExportError
          ? "video.upload.tier_low_unavailable" : "video.upload.tier_low_failed", record: &record)
      try await repository.save(record)
      return record
    }
    try requireLiveWakeContext(recordID: record.id, generation: generation)
    guard await abandonRemoteSession(record: &record) else { throw URLError(.cannotConnectToHost) }
    try requireLiveWakeContext(recordID: record.id, generation: generation)
    record.transfer.usesLowRendition = true
    record.sizeBytes = size
    reportUpload("video.upload.tier_low", record: &record)
    try await repository.save(record)
    return record
  }
}

extension VideoTransferState {
  mutating func resetSpeedSample() {
    sampleStartedAt = nil
    sampleBytes = nil
  }
}

import CoreModels
import Foundation

extension VideoUploadManager {
  func needsReplacement(attachmentID: UUID) async -> Bool {
    guard let record = try? await repository.fetch(id: attachmentID), record.status != .uploaded
    else {
      return false
    }
    return !hasTransferFile(record)
      && retainedSourceURL(recordID: attachmentID) == nil
  }

  /// Restores only missing media, preserving the durable identity and set binding.
  /// Copy first: picker/import failures must never remove the recovery record.
  func replaceMissingSource(attachmentID: UUID, sourceURL: URL, handoff: BarSpeedHandoff? = nil)
    async throws
  {
    try await serializePendingSetMutation {
      try await self.performReplaceMissingSource(
        attachmentID: attachmentID, sourceURL: sourceURL, handoff: handoff)
    }
  }

  private func performReplaceMissingSource(
    attachmentID: UUID, sourceURL: URL, handoff: BarSpeedHandoff? = nil
  ) async throws {
    guard !removingRecordIDs.contains(attachmentID), activeUploads[attachmentID] == nil,
      var record = try await repository.fetch(id: attachmentID), record.status != .uploaded,
      await needsReplacement(attachmentID: attachmentID)
    else { return }
    let duration = try await diagnosedDuration(of: sourceURL)
    guard duration <= configuration.maxDurationSeconds + Self.durationGraceSeconds else {
      VideoProcessingDiagnostics().report(.duration, code: .tooLong)
      throw VideoUploadError.durationExceedsLimit(
        seconds: duration, maxSeconds: configuration.maxDurationSeconds)
    }
    guard !removingRecordIDs.contains(attachmentID),
      try await repository.fetch(id: attachmentID) != nil
    else { return }
    try FileManager.default.createDirectory(at: filesDirectory, withIntermediateDirectories: true)
    let destination = sourceFileURL(recordID: attachmentID, pathExtension: sourceURL.pathExtension)
    try FileManager.default.copyItem(at: sourceURL, to: destination)
    var committed = false
    defer { if !committed { try? FileManager.default.removeItem(at: destination) } }
    // A different album selection cannot reuse signatures and ETags for the missing bytes.
    guard await abandonRemoteSession(record: &record) else { throw URLError(.cannotConnectToHost) }
    guard !removingRecordIDs.contains(attachmentID) else { throw CancellationError() }
    record.transfer = VideoTransferState()
    if record.pendingDraftID != nil { record.status = .pending }
    try await repository.save(record)
    committed = true
    #if MEETPR_VBT
      // A replacement reuses the attachment ID. Retire the reading only after
      // the new attachment is durable, without making upload depend on VBT I/O.
      replaceSpeed(handoff, for: record)
    #endif
    delivery("replaced", record)
    confirmedVideo(
      attachmentID, student: record.studentID,
      log: record.pendingDraftID == nil ? record.setLogID : nil, slot: record.pendingSetSlot)
    guard !removingRecordIDs.contains(attachmentID) else { throw CancellationError() }
    try? FileManager.default.removeItem(at: sourceURL)
    await retry(attachmentID: attachmentID, manual: false)
  }
}

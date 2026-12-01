import CoreModels
import Foundation

extension VideoUploadManager {
  /// The exporter writes the MP4 before committing its byte count. A file left
  /// behind by an interrupted export cannot be uploaded as a finished video.
  func hasCommittedExport(for record: VideoAttachment) -> Bool {
    guard record.sizeBytes > 0,
      let actualSize = try? fileURL(for: record).resourceValues(forKeys: [.fileSizeKey]).fileSize
    else { return false }
    return Int64(actualSize) == record.sizeBytes
  }

  func needsReplacement(attachmentID: UUID) async -> Bool {
    guard let record = try? await repository.fetch(id: attachmentID), record.status != .uploaded
    else {
      return false
    }
    return !hasCommittedExport(for: record)
      && retainedSourceURL(recordID: attachmentID) == nil
  }

  /// Restores only missing media, preserving the durable identity and set binding.
  /// Copy first: picker/import failures must never remove the recovery record.
  func replaceMissingSource(attachmentID: UUID, sourceURL: URL) async throws {
    guard !removingRecordIDs.contains(attachmentID), activeUploads[attachmentID] == nil,
      let record = try await repository.fetch(id: attachmentID), record.status != .uploaded,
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
    try? FileManager.default.removeItem(at: sourceURL)
    await retry(attachmentID: attachmentID)
  }
}

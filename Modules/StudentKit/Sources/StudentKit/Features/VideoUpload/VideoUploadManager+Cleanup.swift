import CoreModels
import Foundation
import Networking

struct VideoChunkCleanupResult: Sendable {
  let generation: Int
  let isDurable: Bool
}

extension VideoUploadManager {
  /// Server already confirmed deletion. Never touch a newer take on the same set.
  func finishConfirmedRemoval(_ removal: ConfirmedSetVideoRemoval, studentID: UUID) async throws {
    for attachment in try await repository.fetch(setLogID: removal.setID)
    where attachment.studentID == studentID && attachment.remoteAttachmentID == removal.videoID
      && attachment.status == .uploaded && attachment.pendingDraftID == nil
    {
      await remove(attachmentID: attachment.id)
      guard try await repository.fetch(id: attachment.id) == nil else {
        throw CocoaError(.fileWriteUnknown)
      }
    }
    broadcast(.deliveredVideoRemoved(removal.videoID))
  }

  /// Local cleanup also aborts unfinished uploads. Only an explicit deletion
  /// from training replay requests removal of a delivered attachment.
  public func remove(attachmentID: UUID) async {
    await remove(attachmentID: attachmentID, waitsForPendingBinding: true)
  }

  @discardableResult
  func remove(
    attachmentID: UUID, waitsForPendingBinding: Bool, replacing: Bool = false,
    fromReplay: Bool = false
  ) async -> Bool {
    // The teardown below clears the active/retry markers before the record
    // row disappears; a cancelParts-triggered session-finished sweep must not
    // treat that intermediate state as dormant and revive the upload.
    guard removingRecordIDs.insert(attachmentID).inserted else { return false }
    defer { removingRecordIDs.remove(attachmentID) }
    // Mark intent before waiting: an in-flight bind must stop publishing or
    // uploading, then deletion runs after its last repository write settles.
    if waitsForPendingBinding { await pendingSetMutation?.value }
    let removed = await removeAfterBinding(
      attachmentID: attachmentID, replacing: replacing, fromReplay: fromReplay)
    // The removal marker may have suppressed the upload's final event after its save.
    if fromReplay, !removed, let latest = try? await repository.fetch(id: attachmentID) {
      broadcast(.updated(latest, progress: nil))
    }
    return removed
  }

  private func removeAfterBinding(
    attachmentID: UUID, replacing: Bool, fromReplay: Bool
  ) async -> Bool {
    // Check the persisted state after binding, before even changing the local generation.
    var deletedRemoteID: UUID?
    if fromReplay {
      guard let record = try? await repository.fetch(id: attachmentID) else { return false }
      if record.status == .uploaded {
        guard let remoteID = record.remoteAttachmentID else { return false }
        do {
          try await service.deleteDelivered(attachmentID: remoteID, studentID: record.studentID)
          deletedRemoteID = remoteID
        } catch {
          return false
        }
      }
    }
    return await finishRemoval(
      attachmentID: attachmentID, replacing: replacing, fromReplay: fromReplay,
      deletedRemoteID: deletedRemoteID)
  }

  private func finishRemoval(
    attachmentID: UUID, replacing: Bool, fromReplay: Bool, deletedRemoteID: UUID?
  ) async -> Bool {
    await persistNewUploadGeneration(recordID: attachmentID)
    if let task = activeUploads[attachmentID] {
      task.cancel()
      activeUploads[attachmentID] = nil
      activeUploadOwnerships[attachmentID] = nil
    }
    scheduledRetries[attachmentID]?.cancel()
    scheduledRetries[attachmentID] = nil
    scheduledRetryGenerations[attachmentID] = nil
    await service.cancelParts(recordID: attachmentID)
    guard var record = try? await repository.fetch(id: attachmentID) else { return false }

    // Never unlink a different delivery that appeared while cancellation was suspended.
    if fromReplay && record.status == .uploaded {
      guard let deletedRemoteID, record.remoteAttachmentID == deletedRemoteID else { return false }
    }
    if record.status != .uploaded {
      guard await abandonRemoteSession(record: &record) else { return false }
    }
    guard await removeOwnedFiles(record) else { return false }
    do {
      try await repository.delete(id: attachmentID)
    } catch {
      return false
    }
    // Keep one monotonic tombstone per deleted record. Any suspended fetch or
    // fetchAll snapshot still carries an older persisted generation, so it can
    // never pass snapshot validation or reseed the in-memory authority.
    advanceUploadGeneration(recordID: attachmentID)
    #if MEETPR_VBT
      BarSpeedSet.remember(nil, for: record)
      if replacing {
        // A retake owns the set now. Its earlier reading must not count twice.
        scheduleSpeedWork { [record] in
          await BarSpeedStore.shared.invalidate(student: record.studentID, video: record.id)
        }
      }
    #endif
    delivery(replacing ? "replaced" : "removed", record)
    if let deletedRemoteID { broadcast(.deliveredVideoRemoved(deletedRemoteID, fromReplay: true)) }
    broadcast(.removed(setLogID: record.setLogID, attachmentID: attachmentID))
    return true
  }

  private func removeOwnedFiles(_ record: VideoAttachment) async -> Bool {
    guard await removeLocalFileOrPersistCleanupIntent(at: lowURL(for: record)),
      await removeLocalFileOrPersistCleanupIntent(record),
      await removeRetainedSourceFilesOrPersistCleanupIntent(recordID: record.id)
    else { return false }
    return await removeChunkFiles(recordID: record.id).isDurable
  }

  func fileURL(for record: VideoAttachment) -> URL {
    filesDirectory.appendingPathComponent(record.localFileName ?? "\(record.id.uuidString).mp4")
  }

  /// The upload rendition, whatever file the record currently plays.
  func exportedFileURL(recordID: UUID) -> URL {
    filesDirectory.appending(path: "\(recordID.uuidString).mp4")
  }

  func playsRetainedSource(_ record: VideoAttachment) -> Bool {
    BarSpeedAccess.enabled && record.status == .uploaded
      && record.localFileName?.hasPrefix("\(record.id.uuidString).source.") == true
  }

  func sourceFileURL(recordID: UUID, pathExtension: String) -> URL {
    let normalizedExtension = pathExtension.isEmpty ? "mov" : pathExtension.lowercased()
    return filesDirectory.appending(path: "\(recordID.uuidString).source.\(normalizedExtension)")
  }

  func retainedSourceURL(recordID: UUID) -> URL? {
    retainedSourceFileURLs(recordID: recordID).first
  }

  func retainedSourceFileURLs(recordID: UUID) -> [URL] {
    let prefix = "\(recordID.uuidString).source."
    return localSourceFileURLs().filter { $0.lastPathComponent.hasPrefix(prefix) }
  }

  func chunkDirectory(recordID: UUID) -> URL {
    filesDirectory.appending(path: "\(recordID.uuidString).parts", directoryHint: .isDirectory)
  }

  @discardableResult
  func removeChunkFiles(recordID: UUID) async -> VideoChunkCleanupResult {
    let generation = await persistNewUploadGeneration(recordID: recordID)
    let directory = chunkDirectory(recordID: recordID)
    guard FileManager.default.fileExists(atPath: directory.path) else {
      return VideoChunkCleanupResult(generation: generation, isDurable: true)
    }
    let directoryName = directory.lastPathComponent

    do {
      try await localCleanupStore.enqueue(directoryName)
    } catch {
      do {
        try removeLocalFile(directory)
        return VideoChunkCleanupResult(generation: generation, isDurable: true)
      } catch {
        return VideoChunkCleanupResult(generation: generation, isDurable: false)
      }
    }

    do {
      try removeLocalFile(directory)
      try? await localCleanupStore.remove(directoryName)
    } catch {}
    return VideoChunkCleanupResult(generation: generation, isDurable: true)
  }

  func cleanTerminalChunkFiles(studentID: UUID) async {
    let records = (try? await repository.fetchAll(studentID: studentID)) ?? []
    for record in records where record.status == .uploaded || record.status == .failed {
      let directory = chunkDirectory(recordID: record.id)
      guard FileManager.default.fileExists(atPath: directory.path) else { continue }
      _ = await removeChunkFiles(recordID: record.id)
    }
  }

  /// Mirrors the remote-abort queue: once the file name is durable, the local
  /// record can be forgotten even if the immediate unlink fails. If neither
  /// persistence nor deletion succeeds, the record remains the cleanup owner.
  func removeLocalFileOrPersistCleanupIntent(_ record: VideoAttachment) async -> Bool {
    await removeLocalFileOrPersistCleanupIntent(at: fileURL(for: record))
  }

  func removeRetainedSourceFilesOrPersistCleanupIntent(recordID: UUID) async -> Bool {
    for url in retainedSourceFileURLs(recordID: recordID) {
      guard await removeLocalFileOrPersistCleanupIntent(at: url) else { return false }
    }
    return true
  }

  func removeLocalFileOrPersistCleanupIntent(at url: URL) async -> Bool {
    guard FileManager.default.fileExists(atPath: url.path) else { return true }
    let fileName = url.lastPathComponent

    do {
      try await localCleanupStore.enqueue(fileName)
    } catch {
      do {
        try removeLocalFile(url)
        return true
      } catch {
        return false
      }
    }

    do {
      try removeLocalFile(url)
      try? await localCleanupStore.remove(fileName)
    } catch {}
    return true
  }

  func flushPendingLocalCleanups() async {
    let fileNames = (try? await localCleanupStore.pendingFileNames()) ?? []
    for fileName in fileNames {
      let url = filesDirectory.appending(path: fileName)
      if FileManager.default.fileExists(atPath: url.path) {
        do {
          try removeLocalFile(url)
        } catch {
          continue
        }
      }
      try? await localCleanupStore.remove(fileName)
    }
  }

  func cleanRetainedVideos(studentID: UUID) async {
    let records = (try? await repository.fetchAll(studentID: studentID)) ?? []
    await cleanTerminalAndOrphanSourceFiles()
    #if MEETPR_VBT
      await speedWork?.value
      let measured = await BarSpeedStore.shared.reconcile(records, student: studentID)
    #endif
    for record in records where record.status == .uploaded && record.transfer.usesLowRendition {
      _ = await removeLocalFileOrPersistCleanupIntent(at: lowURL(for: record))
    }

    #if MEETPR_VBT
      let files = records.map { record in
        var file = retainedVideoFile(for: record)
        if playsRetainedSource(record) {
          file.kind = measured.contains(record.id) ? .measuredOriginal : .unmeasuredOriginal
        }
        return file
      }
    #else
      let files = records.map(retainedVideoFile)
    #endif
    let removals = RetainedVideoCleanupPolicy.attachmentIDsToRemove(
      from: files,
      now: now(),
      calendar: .autoupdatingCurrent
    )
    await removeRetainedVideoFiles(records: records, attachmentIDs: removals)
  }

  private func cleanTerminalAndOrphanSourceFiles() async {
    let sourceFiles = localSourceFileURLs()
    for sourceURL in sourceFiles {
      guard let recordID = sourceRecordID(from: sourceURL) else {
        _ = await removeLocalFileOrPersistCleanupIntent(at: sourceURL)
        continue
      }
      guard !retainingSourceRecordIDs.contains(recordID) else { continue }
      let record: VideoAttachment?
      do { record = try await repository.fetch(id: recordID) } catch { continue }
      guard let record else {
        guard !retainingSourceRecordIDs.contains(recordID) else { continue }
        _ = await removeLocalFileOrPersistCleanupIntent(at: sourceURL)
        continue
      }
      if record.status == .uploaded, record.pendingDraftID == nil {
        #if MEETPR_VBT
          if playsRetainedSource(record) {
            _ = await removeLocalFileOrPersistCleanupIntent(at: exportedFileURL(recordID: recordID))
            continue
          }
          BarSpeedSet.remember(nil, for: record)
        #endif
        _ = await removeLocalFileOrPersistCleanupIntent(at: sourceURL)
      }
    }
  }

  private func retainedVideoFile(for record: VideoAttachment) -> RetainedVideoFile {
    let playsSource = playsRetainedSource(record)
    let exportedSize =
      playsSource
      ? 0
      : record.localFileName.map {
        localFileSize(at: filesDirectory.appending(path: $0))
      } ?? 0
    let lowSize = localFileSize(at: lowURL(for: record))
    let sourceSize = retainedSourceFileURLs(recordID: record.id).reduce(into: Int64.zero) {
      $0 += localFileSize(at: $1)
    }
    return RetainedVideoFile(
      attachmentID: record.id,
      status: record.pendingDraftID == nil ? record.status : .pending,
      trainingDate: playsSource ? record.recordedAt : record.trainingDate,
      recordedAt: record.recordedAt,
      sizeBytes: exportedSize + sourceSize + lowSize
    )
  }

  private func removeRetainedVideoFiles(
    records: [VideoAttachment],
    attachmentIDs: Set<UUID>
  ) async {
    for record in records where attachmentIDs.contains(record.id) {
      guard await removeLocalFileOrPersistCleanupIntent(at: lowURL(for: record)) else { continue }
      if let localFileName = record.localFileName {
        let url = filesDirectory.appending(path: localFileName)
        do {
          if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
          }
        } catch {
          continue
        }
      }
      guard await removeRetainedSourceFilesOrPersistCleanupIntent(recordID: record.id) else {
        continue
      }
      #if MEETPR_VBT
        BarSpeedSet.remember(nil, for: record)
      #endif
      var cleaned = record
      cleaned.localFileName = nil
      try? await repository.save(cleaned)
      broadcast(.updated(cleaned, progress: nil))
    }
  }

  private func localSourceFileURLs() -> [URL] {
    let urls =
      (try? FileManager.default.contentsOfDirectory(
        at: filesDirectory,
        includingPropertiesForKeys: nil
      )) ?? []
    return
      urls
      .filter { $0.lastPathComponent.contains(".source.") }
      .sorted { $0.lastPathComponent < $1.lastPathComponent }
  }

  private func sourceRecordID(from url: URL) -> UUID? {
    guard let markerRange = url.lastPathComponent.range(of: ".source.") else { return nil }
    return UUID(uuidString: String(url.lastPathComponent[..<markerRange.lowerBound]))
  }

  private func localFileSize(at url: URL) -> Int64 {
    let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
    return attributes?[.size] as? Int64 ?? 0
  }

  func resetRemoteSession(on record: inout VideoAttachment) {
    record.transfer.resetSpeedSample()
    record.transfer.retryRequestAfter = nil
    record.transfer.retryCompleteAfter = nil
    record.transfer.sessionPartSize = nil
    record.transfer.invalidPartsRetries = 0
    record.remoteAttachmentID = nil
    record.uploadPartCount = 0
    record.uploadPartTargets = []
    record.uploadedParts = []
  }

}

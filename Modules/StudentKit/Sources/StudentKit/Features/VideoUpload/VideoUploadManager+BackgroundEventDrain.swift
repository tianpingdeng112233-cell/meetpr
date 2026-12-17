import CoreModels
import Foundation

extension VideoUploadManager {
  func finishBackgroundSessionEvents(
    identifier: String,
    completionToken: BackgroundUploadEventToken
  ) async {
    backgroundEventDrainTasks[identifier]?.cancel()
    backgroundEventDrainTasks[identifier] = nil
    backgroundEventDrainTokens[identifier] = nil
    pendingBackgroundFinishTokens[identifier, default: []].insert(completionToken)
    await drainRestoredBackgroundRecordsSingleFlight(identifier: identifier)
  }

  func scheduleManualBackgroundEventDrain(identifier: String) {
    backgroundEventDrainTasks[identifier]?.cancel()
    let token = UUID()
    backgroundEventDrainTokens[identifier] = token
    backgroundEventDrainTasks[identifier] = Task { [weak self] in
      do {
        try await Task.sleep(for: .milliseconds(100))
        await self?.drainManualBackgroundEvents(identifier: identifier, token: token)
      } catch {}
    }
  }

  private func drainManualBackgroundEvents(identifier: String, token: UUID) async {
    guard backgroundEventDrainTokens[identifier] == token else { return }
    backgroundEventDrainTasks[identifier] = nil
    backgroundEventDrainTokens[identifier] = nil
    guard
      !BackgroundUploadCompletionRegistry.shared.hasPendingHandler(identifier: identifier)
    else { return }
    await drainRestoredBackgroundRecordsSingleFlight(identifier: identifier)
  }

  private func drainRestoredBackgroundRecordsSingleFlight(identifier: String) async {
    guard drainingBackgroundSessionIdentifiers.insert(identifier).inserted else { return }
    var pendingExports: Set<UUID> = []

    repeat {
      let records = restoredBackgroundRecords.removeValue(forKey: identifier) ?? [:]
      let recordIDs = Set(records.keys)
      drainingBackgroundRecordIDs.formUnion(recordIDs)
      await processRestoredBackgroundRecords(records)
      await sweepDormantBackgroundRecords(
        excluding: drainingBackgroundRecordIDs.union(manualHarvestingRecordIDs),
        pendingExports: &pendingExports
      )
      drainingBackgroundRecordIDs.subtract(recordIDs)
    } while !(restoredBackgroundRecords[identifier]?.isEmpty ?? true)

    await completionRecovery?(self)
    let finishTokens = pendingBackgroundFinishTokens.removeValue(forKey: identifier) ?? []
    for token in finishTokens {
      BackgroundUploadCompletionRegistry.shared.acknowledgeEvent(token)
    }
    BackgroundUploadCompletionRegistry.shared.discardDeliveredSessionIfNoHandler(
      identifier: identifier
    )
    drainingBackgroundSessionIdentifiers.remove(identifier)
    await resumePendingExports(pendingExports)
  }

  private func processRestoredBackgroundRecords(
    _ records: [UUID: RestoredBackgroundRecord]
  ) async {
    for (recordID, restoredRecord) in records {
      if manualHarvestingRecordIDs.contains(recordID) {
        // Manual recovery owns cancellation and replacement for this record.
        // Its generation was already advanced, so queued old-session events
        // are acknowledged below without starting another wake writer.
      } else if let failure = restoredRecord.failure,
        let generation = restoredRecord.generation
      {
        if restoredRecord.failures.count > 1,
          var record = try? await repository.fetch(id: recordID),
          (try? requireLiveWakeContext(recordID: recordID, generation: generation)) != nil
        {
          for cause in restoredRecord.failures {
            if UploadFailureClassification.classify(cause, at: .part) == .network {
              record.transfer.hadNetworkFailure = true
            }
            reportUpload(UploadFailureClassification.code(cause, stage: .part), record: &record)
          }
          try? await repository.save(record)
        }
        await handleUploadFailure(
          recordID: recordID,
          error: UploadStageFailure(
            stage: .part, cause: failure, partNumbers: restoredRecord.failedParts),
          generation: generation
        )
      } else {
        await continueDuringBackgroundWake(recordID: recordID)
      }

      await completionRecovery?(self)
      for token in restoredRecord.tokens {
        BackgroundUploadCompletionRegistry.shared.acknowledgeEvent(token)
      }
    }
  }

  private func sweepDormantBackgroundRecords(
    excluding excludedRecordIDs: Set<UUID>, pendingExports: inout Set<UUID>
  ) async {
    for studentID in recoveringStudentIDs {
      let dormantRecords = (try? await repository.fetchAll(studentID: studentID)) ?? []
      // Records with a live pipeline task are not dormant: waking them here
      // would run a second writer under the same generation (duplicate part
      // writes/PUTs, spurious localFileMissing before the export lands).
      for record in dormantRecords
      where record.pendingDraftID == nil && record.status != .uploaded
        && record.status != .failed
        && !excludedRecordIDs.contains(record.id)
        && activeUploads[record.id] == nil
        && scheduledRetries[record.id] == nil
        && !removingRecordIDs.contains(record.id)
        && !manualHarvestingRecordIDs.contains(record.id)
        && !retainingSourceRecordIDs.contains(record.id)
      {
        // An intact source awaiting export has no MP4 to resume. Finish the
        // OS callback before handing a cold record back to foreground recovery.
        if record.status == .pending, record.sizeBytes == 0, record.remoteAttachmentID == nil,
          retainedSourceURL(recordID: record.id) != nil
        {
          pendingExports.insert(record.id)
        } else {
          await continueDuringBackgroundWake(record)
        }
      }
    }
  }
}

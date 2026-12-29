import CoreModels
import Foundation

extension VideoAttachmentViewModel {
  /// Shared camera/library handoff. Persist ownership before asking the set
  /// repository for an ID; a failed save or load-generation change keeps it.
  func attach(
    sourceURL: URL, draftID: UUID, studentID: UUID, trainingDate: Date,
    slot: VideoAttachment.SetSlot? = nil, receipt: VideoSubmission.Receipt? = nil,
    speed: VideoSubmission? = nil,
    resolveSetLogID: @MainActor () async -> UUID?
  ) async {
    clearProcessingFailure()
    do {
      let record = try await manager.retainForSet(
        sourceURL: sourceURL, draftID: draftID, studentID: studentID,
        trainingDate: trainingDate, slot: slot, receipt: receipt, speedSet: speed?.speedSet,
        handoff: speedHandoff(speed))
      apply(.updated(record, progress: 0))
      // No set ID yet (offline or the save is still queued) is the normal
      // pending path: the retained row stays and binds once the set saves.
      guard let setLogID = await resolveSetLogID() else { return }
      if await bind(record: record, setLogID: setLogID) {
        // Both the durable source/record and canonical association now exist.
        // Failed resolution keeps this caller-owned fallback untouched.
        try? FileManager.default.removeItem(at: sourceURL)
      }
    } catch {
      receipt?.fail()
      reportVideoProcessingFailure(draftID: draftID)
    }
  }

  func pendingRowState(
    draftID: UUID, trainingDate: Date, slot: VideoAttachment.SetSlot? = nil
  ) -> RowState? {
    rowStates.values.filter {
      $0.attachment.awaitsSet(draftID: draftID, trainingDate: trainingDate, slot: slot)
    }.max { $0.attachment.recordedAt < $1.attachment.recordedAt }
  }

  /// Called when workout state changes (save success or returning to a day).
  /// Only already-resolved IDs are consumed here; failed saves never loop.
  func resumePendingAttachments(workout: TodayWorkoutViewModel, studentID: UUID) async {
    let records = await manager.attachments(studentID: studentID)
    for record in records {
      guard let draftID = record.pendingDraftID,
        let setLogID = workout.videoSetLogID(
          draftID: draftID, trainingDate: record.trainingDate, slot: record.pendingSetSlot)
      else { continue }
      await bind(record: record, setLogID: setLogID)
    }
  }

  func retryPending(
    setLogID: UUID, resolveSetLogID: @MainActor () async -> UUID?
  ) async {
    guard let record = rowStates[setLogID]?.attachment else { return }
    await retryPending(record, resolveSetLogID: resolveSetLogID)
  }

  func matchingDraft(for record: VideoAttachment, in workout: TodayWorkoutViewModel)
    -> TodayWorkoutViewModel.SetRowDraft?
  {
    guard workout.currentDay?.scheduledDate == record.trainingDate else { return nil }
    return workout.currentDrafts?.first {
      record.awaitsSet(draftID: $0.id, trainingDate: record.trainingDate, slot: $0.pendingVideoSlot)
    }
  }

  func retryPending(_ record: VideoAttachment, workout: TodayWorkoutViewModel?, manual: Bool = true)
    async
  {
    if let workout, let draft = matchingDraft(for: record, in: workout) {
      if let queue = workout.setSyncQueue,
        let pending = queue.records.first(where: {
          $0.isPending && $0.draft.id == draft.id && $0.trainingDate == record.trainingDate
        }), await !manager.needsReplacement(attachmentID: record.id)
      {
        if manual { await manager.delivery("retry", record) }
        queue.retryNow(dayID: pending.dayID)
        return
      }
      await retryPending(record, manual: manual) {
        if let id = workout.videoSetLogID(draftID: draft.id, trainingDate: record.trainingDate) {
          return id
        }
        return await workout.resolveVideoSetLogID(
          draftID: draft.id, trainingDate: record.trainingDate)
      }
    } else {
      await retryPending(record, manual: manual) { nil }
    }
  }

  func retryPending(
    _ record: VideoAttachment, manual: Bool = true, resolveSetLogID: @MainActor () async -> UUID?
  ) async {
    if manual { await manager.delivery("retry", record) }
    if await manager.needsReplacement(attachmentID: record.id) {
      missingAttachment = record
      return
    }
    guard record.pendingDraftID != nil,
      let canonicalID = await resolveSetLogID()
    else {
      reportVideoProcessingFailure(draftID: record.pendingDraftID)
      return
    }
    await bind(record: record, setLogID: canonicalID)
  }

  @discardableResult
  private func bind(record: VideoAttachment, setLogID: UUID) async -> Bool {
    do {
      if let bound = try await manager.bindPending(recordID: record.id, setLogID: setLogID) {
        clearProcessingFailure()
        apply(.removed(setLogID: record.setLogID, attachmentID: record.id))
        if rowStates[bound.setLogID]?.attachment.id != bound.id {
          apply(.updated(bound, progress: 0))
        }
        return true
      }
    } catch is CancellationError {
      // A newer selection or removal superseded this bind; nothing failed.
    } catch {
      reportVideoProcessingFailure(draftID: record.pendingDraftID)
    }
    return false
  }
}

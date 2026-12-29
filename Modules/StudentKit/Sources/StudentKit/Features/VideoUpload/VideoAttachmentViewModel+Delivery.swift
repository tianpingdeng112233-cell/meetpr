import CoreModels
import Foundation

extension VideoAttachmentViewModel {
  func retryFailures(
    studentID: UUID, workout: TodayWorkoutViewModel, trainingDate: Date? = nil,
    afterReplacement: Bool = false
  ) async {
    let records = await manager.attachments(studentID: studentID)
    let selected: [VideoAttachment]
    if afterReplacement, let trainingDate, workout.currentDrafts == nil {
      // The replacement sheet can finish before the workout has loaded its rows.
      selected = records.filter { $0.trainingDate == trainingDate }
    } else if let trainingDate {
      var seen = Set<UUID>()
      selected = (workout.currentDrafts ?? []).compactMap {
        VideoDeliveryPresentation.attachment(for: $0, trainingDate: trainingDate, in: records)
      }.filter { seen.insert($0.id).inserted }
    } else {
      selected = records
    }
    for record in selected where VideoDeliveryPresentation.hasFailure(record) {
      let needsReplacement = await manager.needsReplacement(attachmentID: record.id)
      if record.pendingDraftID != nil,
        matchingDraft(for: record, in: workout) == nil
      {
        continue
      }
      if needsReplacement {
        if missingAttachment == nil { missingAttachment = record }
        continue
      }
      if record.pendingDraftID != nil {
        await retryPending(record, workout: workout, manual: !afterReplacement)
      } else {
        await manager.retry(attachmentID: record.id, manual: !afterReplacement)
      }
    }
  }

  func restoreMissingVideo(
    _ record: VideoAttachment, sourceURL: URL, speed: VideoSubmission? = nil
  ) async -> Bool {
    do {
      try await manager.replaceMissingSource(
        attachmentID: record.id, sourceURL: sourceURL, handoff: speedHandoff(speed))
      if missingAttachment?.id == record.id { missingAttachment = nil }
      clearProcessingFailure()
      return true
    } catch {
      reportVideoProcessingFailure()
      return false
    }
  }
}

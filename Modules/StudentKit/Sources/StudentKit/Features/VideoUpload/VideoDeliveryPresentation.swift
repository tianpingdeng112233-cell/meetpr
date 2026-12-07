import CoreModels
import Foundation

/// Only recordings that require the student to act appear as failures.
struct VideoDeliveryPresentation: Equatable, Sendable {
  let failedDraftIDs: Set<UUID>
  var failureCount: Int { failedDraftIDs.count }

  init(drafts: [TodayWorkoutSetRowDraft], trainingDate: Date, attachments: [VideoAttachment]) {
    failedDraftIDs = Set(
      drafts.compactMap { draft in
        guard
          let attachment = Self.attachment(for: draft, trainingDate: trainingDate, in: attachments),
          Self.hasFailure(attachment)
        else { return nil }
        return draft.id
      })
  }

  static func attachment(
    for draft: TodayWorkoutSetRowDraft, trainingDate: Date, in attachments: [VideoAttachment]
  ) -> VideoAttachment? {
    let pending = attachments.filter {
      $0.awaitsSet(draftID: draft.id, trainingDate: trainingDate, slot: draft.pendingVideoSlot)
    }.max { $0.recordedAt < $1.recordedAt }
    return pending
      ?? attachments.filter {
        $0.pendingDraftID == nil && $0.setLogID == draft.loggedSetID
      }.max { $0.recordedAt < $1.recordedAt }
  }

  static func hasFailure(_ attachment: VideoAttachment) -> Bool {
    attachment.status == .failed
  }
}

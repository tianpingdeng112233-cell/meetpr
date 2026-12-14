import CoreModels
import Foundation

/// Only recordings that require the student to act appear as failures.
struct VideoDeliveryPresentation: Equatable, Sendable {
  let failedDraftIDs: Set<UUID>
  var failureCount: Int { failedDraftIDs.count }

  init(drafts: [TodayWorkoutSetRowDraft], trainingDate: Date, attachments: [VideoAttachment]) {
    let index = WorkoutVideoScope.Index(attachments, date: trainingDate)
    failedDraftIDs = Set(
      drafts.compactMap { draft in
        guard
          let attachment = index.attachment(for: .init(draft)),
          Self.hasFailure(attachment)
        else { return nil }
        return draft.id
      })
  }

  static func attachment(
    for draft: TodayWorkoutSetRowDraft, trainingDate: Date, in attachments: [VideoAttachment]
  ) -> VideoAttachment? {
    WorkoutVideoScope.Index(attachments, date: trainingDate).attachment(for: .init(draft))
  }

  static func hasFailure(_ attachment: VideoAttachment) -> Bool {
    attachment.status == .failed
  }
}

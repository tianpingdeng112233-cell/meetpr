import CoreModels
import Foundation

struct VideoReplayContext {
  let attachment: VideoAttachment
  let canEdit: @MainActor () -> Bool
  let close: () -> Void
}

struct VideoReplayContent: Equatable, Sendable {
  enum Action: Sendable { case retry, replace, delete }

  let title: String
  let actions: [Action]
  let progress: Double?
  let showsLocalHint: Bool
  let delivered: Bool

  init(state: VideoAttachmentV3State, progress: Double?, hasLocalVideo: Bool) {
    var fraction: Double?
    var delivered = false
    switch state {
    case .attached(_, let canDelete, let sent):
      delivered = sent
      actions = canDelete ? [.replace, .delete] : [.replace]
      if sent {
        title = StudentStrings.localized(.videoAttachmentV3Controls006)
      } else {
        let sending = StudentStrings.localized(.studentBlackGoldChatView025)
        if let progress, progress.isFinite, progress > 0 {
          let value = min(1, progress)
          fraction = value
          title = sending + " · " + value.formatted(.percent.precision(.fractionLength(0)))
        } else {
          title = sending
        }
      }
    case .failed:
      title = StudentStrings.localized(.videoAttachmentV3Controls008)
      actions = [.retry, .replace, .delete]
    case .preparing, .choices:
      title = StudentStrings.localized(.videoAttachmentV3Controls003)
      actions = []
    }
    self.progress = fraction
    self.delivered = delivered
    showsLocalHint = state == .failed && hasLocalVideo
  }
}

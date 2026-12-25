import ChatUI
import DesignSystem
import SwiftUI

struct InlineVideoAttachment: View {
  let hasAttachment: Bool
  let playback: SetEntryVideoPlayer
  let badge: VideoBadgeInfo?
  let presentationState: VideoAttachmentV3State
  let processingMessage: String?
  let playbackErrorMessage: String?
  let isLoadingPlayback: Bool
  let retryPlayback: () -> Void
  let playAttachment: () -> Void
  let camera: () -> Void
  let library: () -> Void
  let removeAttachment: () -> Void
  let retryAttachment: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.space2) {
      if hasAttachment {
        // Keep the inline footprint while expanded so the scroll offset is not clamped.
        SetEntryVideoPlayerView(
          playback: playback, badge: badge, isInline: true, retry: retryPlayback
        )
        .opacity(playback.state.isExpanded ? 0 : 1)
        .allowsHitTesting(!playback.state.isExpanded)
        VideoAttachmentV3Controls(
          state: presentationState,
          onCamera: camera, onLibrary: library,
          onCancel: removeAttachment, onRetry: retryAttachment, onDelete: removeAttachment)
      } else {
        HStack(spacing: MeetPRSpacing.space3) {
          Text(StudentStrings.localized(.videoAttachmentSection001))
            .font(.MeetPR.body(size: MeetPRFontMetrics.size16, weight: .medium))
            .foregroundStyle(Color.MeetPR.textPrimary)
          Spacer()
          VideoAttachmentV3Controls(
            state: presentationState,
            onCamera: camera, onLibrary: library,
            onCancel: removeAttachment, onRetry: retryAttachment, onDelete: removeAttachment)
        }
      }
      if let message = processingMessage {
        Text(message)
          .font(.MeetPR.body(size: MeetPRFontMetrics.size11, weight: .medium))
          .foregroundStyle(Color.MeetPR.danger)
      }
      if let playbackErrorMessage {
        HStack(spacing: MeetPRSpacing.space2) {
          Text(playbackErrorMessage)
            .font(.MeetPR.body(size: MeetPRFontMetrics.size11, weight: .medium))
            .foregroundStyle(Color.MeetPR.danger)
          Button(StudentStrings.localized(.videoAttachmentSection002), action: playAttachment)
            .font(.MeetPR.body(size: MeetPRFontMetrics.size11, weight: .semibold))
            .foregroundStyle(Color.MeetPR.goldRGB.opacity(0.72))
            .disabled(isLoadingPlayback)
        }
      }
    }
    .padding(.horizontal, MeetPRSpacing.point14)
    .padding(.vertical, MeetPRSpacing.point11)
    .background(Color.MeetPR.surfaceCard)
    .clipShape(.rect(cornerRadius: MeetPRRadius.card))
  }
}

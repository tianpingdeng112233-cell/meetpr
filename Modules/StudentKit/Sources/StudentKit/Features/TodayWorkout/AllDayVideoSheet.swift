import ChatUI
import CoreModels
import DesignSystem
import SwiftUI

/// Reuses the durable attachment pipeline without exposing the retired set-entry form.
struct AllDayVideoSheet: View {
  let draft: TodayWorkoutSetRowDraft
  let viewModel: TodayWorkoutViewModel
  let studentID: UUID
  let trainingDate: Date
  var dayID: UUID?
  let videoViewModel: VideoAttachmentViewModel
  let attachment: VideoAttachment?
  let notifications: StudentNotificationsCoordinator?
  @State var playback = SetEntryVideoPlayer(preservesPlaybackIntentOnFailure: true)
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var currentDraft: TodayWorkoutSetRowDraft? {
    guard viewModel.currentDay?.scheduledDate == trainingDate else { return nil }
    return viewModel.currentDrafts?.first {
      $0.id == draft.id
        || (draft.loggedSetID != nil && $0.loggedSetID == draft.loggedSetID)
        || (draft.pendingVideoSlot != nil && $0.pendingVideoSlot == draft.pendingVideoSlot)
    }
  }

  private var currentBadge: VideoBadgeInfo { (currentDraft ?? draft).videoBadge }

  var canEdit: Bool {
    // A set caught up on today stays editable even though its day was finished earlier (spec 135).
    guard viewModel.currentDay?.id == dayID, let row = currentDraft, viewModel.canWriteRow(row)
    else { return false }
    return notifications == nil || notifications?.activeCoach != nil
  }

  var body: some View {
    if let attachment {
      TimelineView(.periodic(from: .now, by: 60)) { _ in
        section(replay: .init(attachment: attachment, canEdit: { canEdit }, close: close))
      }
      .preferredColorScheme(.dark)
    } else {
      legacyPresentation()
    }
  }

  private func close() {
    playback.stop()
    var transaction = Transaction()
    transaction.disablesAnimations = reduceMotion
    withTransaction(transaction) { dismiss() }
  }

  private func section(replay: VideoReplayContext?) -> VideoAttachmentSection {
    VideoAttachmentSection(
      draftID: draft.id, target: draft.submissionTarget, slot: draft.pendingVideoSlot,
      studentID: studentID, trainingDate: trainingDate, videoViewModel: videoViewModel,
      badge: currentBadge, playback: playback,
      speedSet: viewModel.barSpeedSet(currentDraft ?? draft, student: studentID),
      initialSetLogID: currentDraft?.loggedSetID ?? draft.loggedSetID,
      resolveSetLogID: {
        await viewModel.resolveVideoSetLogID(
          draftID: currentDraft?.id ?? draft.id, trainingDate: trainingDate)
      }, replay: replay)
  }

  private func legacyPresentation() -> some View {
    NavigationStack {
      section(replay: nil)
        .padding(MeetPRSpacing.space4)
        .background(Color.MeetPR.bgBase)
        .toolbar {
          ToolbarItem(placement: .confirmationAction) {
            Button(DesignSystemStrings.done) { dismiss() }
          }
        }
    }
    .interactiveDismissDisabled(playback.state.isExpanded)
    .overlay {
      if playback.state.isExpanded {
        SetEntryVideoPlayerView(playback: playback, badge: currentBadge) {
          Task {
            await playback.retry { attachmentID in
              try await videoViewModel.freshRemotePlaybackURL(attachmentID: attachmentID)
            }
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
      }
    }
    .onDisappear { playback.stop() }
  }
}

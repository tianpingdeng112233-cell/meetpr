import CoreModels
import DesignSystem
import SwiftUI

/// Settling a training day removes editing, never its delivery status or replay.
struct AllDaySetVideoButton: View {
  let draft: TodayWorkoutSetRowDraft
  let trainingDate: Date
  let editable: Bool
  var dayCompleted = false
  let uploads: VideoAttachmentViewModel?
  let replay: CompletedVideoReplayModel?
  let onEditVideo: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var rowState: VideoAttachmentViewModel.RowState? {
    uploads?.pendingRowState(
      draftID: draft.id, trainingDate: trainingDate, slot: draft.pendingVideoSlot)
      ?? draft.loggedSetID.flatMap { uploads?.rowStates[$0] }
  }

  private var attachment: VideoAttachment? {
    rowState?.attachment
      ?? VideoDeliveryPresentation.attachment(
        for: draft, trainingDate: trainingDate, in: replay?.local ?? [])
  }

  private var video: CompletedSetVideo? {
    guard attachment?.pendingDraftID == nil else { return nil }
    return CompletedSetVideo.resolve(
      setLogID: draft.loggedSetID, videos: replay?.videos ?? [],
      local: attachment.map { [$0] } ?? [])
  }

  var hasVideo: Bool { attachment != nil || video != nil }

  var deliveredVideoRemoval: ConfirmedSetVideoRemoval? {
    guard let setID = draft.loggedSetID, let video else { return nil }
    let remoteID: UUID?
    switch video {
    case .remote(let id): remoteID = id
    case .local: remoteID = attachment?.remoteAttachmentID
    }
    return remoteID.map { ConfirmedSetVideoRemoval(setID: setID, videoID: $0) }
  }

  private var status: VideoAttachment.Status? {
    if video != nil { return .uploaded }
    if let attachment {
      // Upload completion alone is not delivery until the video is bound to its set.
      if attachment.status == .uploaded, attachment.pendingDraftID != nil { return .pending }
      return attachment.status
    }
    return nil
  }

  private var accessibilityProgress: String {
    guard status == .uploading || status == .pending else { return "" }
    let size =
      attachment?.transfer.sessionPartSize ?? uploads?.manager.configuration.partSizeBytes
      ?? VideoUploadConfiguration.default.partSizeBytes
    let fraction = rowState?.progress ?? attachment?.uploadFraction(partSize: size) ?? 0
    return fraction.formatted(.percent.precision(.fractionLength(0)))
  }

  var body: some View {
    if editable || status != nil {
      let readOnlyTransfer = !editable && video == nil && status != .failed
      Button(action: openVideo) {
        let style = appearance
        Image(systemName: style.symbol)
          .foregroundStyle(style.icon)
          .font(.MeetPR.system(size: MeetPRFontMetrics.size22, weight: .semibold))
          .frame(width: MeetPRSpacing.point40, height: MeetPRSpacing.point40)
          .background(style.disc, in: .circle)
          .frame(width: MeetPRSpacing.point56, height: MeetPRSpacing.point52)
          .contentShape(.rect)
      }
      .buttonStyle(PressScaleButtonStyle(dimsWhenDisabled: !readOnlyTransfer))
      .disabled(readOnlyTransfer)
      .accessibilityLabel(accessibilityLabel)
      .accessibilityValue(Text(verbatim: accessibilityProgress))
      .task(id: rowState?.attachment.remoteAttachmentID) {
        if let current = rowState?.attachment, current.status == .uploading {
          await uploads?.observeTransfer(of: current)
        }
      }
      .accessibilityIdentifier("allDay.camera.\(draft.id)")
    }
  }

  private struct Appearance {
    let symbol: String
    let icon: Color
    let disc: Color
  }

  private var appearance: Appearance {
    switch status {
    case nil:
      Appearance(symbol: "video", icon: .MeetPR.setCameraIcon, disc: .MeetPR.setCameraBase)
    case .pending, .uploading:
      Appearance(symbol: "video.fill", icon: .MeetPR.textMuted, disc: .MeetPR.setCameraBase)
    case .uploaded:
      Appearance(symbol: "video.fill", icon: .MeetPR.success, disc: .MeetPR.successTint)
    case .failed:
      Appearance(
        symbol: "exclamationmark.triangle.fill", icon: .MeetPR.failure, disc: .MeetPR.dangerSoft)
    }
  }

  private var accessibilityLabel: String {
    switch status {
    case .uploaded: StudentStrings.localized(.setVideoUploadIndicator002)
    case .pending, .uploading:
      StudentStrings.replacing(.videoCompletionUploading, values: ["1"])
    case .failed: StudentStrings.localized(.setVideoUploadIndicator003)
    case nil: StudentStrings.localized(.setVideoUploadIndicator001)
    }
  }

  private func openVideo() {
    if editable {
      switch video {
      case .remote: break
      case .local, nil:
        onEditVideo()
        return
      }
    }
    if let video {
      let row = CompletedDayPresentation.Row(
        draft: draft, unit: .kg, videos: [], local: [], trainingDate: trainingDate)
      var transaction = Transaction()
      let duringTraining = editable && !dayCompleted
      transaction.disablesAnimations = duringTraining && reduceMotion
      withTransaction(transaction) {
        replay?.open(
          video, badge: row.badge, duringTraining: duringTraining, setLogID: row.setLogID)
      }
    } else if status == .failed, let attachment {
      Task { await uploads?.retry(setLogID: attachment.setLogID) }
    }
  }
}

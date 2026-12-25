import DesignSystem
import SwiftUI

struct SetSyncCompletionControl: View {
  var coordinator: SetSyncCompletionCoordinator?
  var progress = TrainingSetProgress([])
  var finishing = false
  let onComplete: () -> Void

  var body: some View {
    switch coordinator?.phase ?? .idle {
    case .idle:
      FinishTrainingButton(action: onComplete, progress: progress, finishing: finishing)
    case .syncing:
      HStack(spacing: MeetPRSpacing.space2) {
        ProgressView().tint(Color.MeetPR.finishText)
        Text(StudentStrings.localized(.setSyncUploading)).bold()
      }
      .font(.body)
      .foregroundStyle(Color.MeetPR.finishText)
      .frame(maxWidth: .infinity)
      .frame(minHeight: MeetPRSpacing.point52)
      .background {
        FinishTrainingBackground(
          fraction: coordinator?.finishesLater == true
            ? progress.fraction : (progress.total == 0 ? 0 : 1))
      }
      .accessibilityIdentifier("setSync.syncing")
    case .failed:
      SetSyncFailureControl(onRetry: onComplete)
    }
  }
}

struct SetSyncFailureControl: View {
  let onRetry: () -> Void

  var body: some View {
    VStack(spacing: MeetPRSpacing.space3) {
      HStack(alignment: .top, spacing: MeetPRSpacing.space2) {
        Image(systemName: "exclamationmark.triangle.fill")
        VStack(alignment: .leading, spacing: MeetPRSpacing.space2) {
          Text(StudentStrings.localized(.setSyncFailedTitle)).bold()
          Text(StudentStrings.localized(.setSyncFailedBody)).font(.subheadline)
            .foregroundStyle(Color.MeetPR.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .font(.body)
      .foregroundStyle(Color.MeetPR.failure)
      .padding(MeetPRSpacing.space4)
      .background(Color.MeetPR.failureSoft, in: .rect(cornerRadius: MeetPRRadius.control))
      Button(StudentStrings.localized(.setSyncRetry), action: onRetry)
        .font(.body).bold()
        .frame(maxWidth: .infinity)
        .frame(minHeight: MeetPRSpacing.point52)
        .foregroundStyle(Color.MeetPR.inkOnGold)
        .background(Color.MeetPR.goldCTA, in: .capsule)
    }
    .accessibilityIdentifier("setSync.failed")
  }
}

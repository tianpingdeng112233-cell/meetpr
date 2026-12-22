import CoreModels
import DesignSystem
import SwiftUI

public struct StudentBindingInvitation: Sendable {
  let pending: BindRequest?
  let open: @MainActor @Sendable () -> Void

  var coachName: String { pending?.coachDisplayName ?? StudentStrings.localized(.bindGateView004) }
  var profileTitle: String {
    pending == nil
      ? StudentStrings.localized(.shellProfileConnect)
      : StudentStrings.replacing(.shellPendingCoach, values: [coachName])
  }
}

extension BindGateState {
  var waitingRequest: BindRequest? {
    guard case .pendingAcceptance(let request) = self else { return nil }
    return request
  }
}

struct BindingInvitationCard: View {
  let invitation: StudentBindingInvitation
  let prompt: StudentStrings.Key

  var body: some View {
    VStack(spacing: MeetPRSpacing.space3) {
      if let pending = invitation.pending {
        Button(action: invitation.open) {
          HStack(spacing: MeetPRSpacing.space3) {
            Image(systemName: "clock")
            VStack(alignment: .leading, spacing: MeetPRSpacing.space1) {
              Text(StudentStrings.replacing(.shellWaiting, values: [invitation.coachName]))
                .font(.headline)
              TimelineView(.periodic(from: pending.submittedAt, by: 60)) { tick in
                Text(
                  tick.date.timeIntervalSince(pending.submittedAt) < 60
                    ? StudentStrings.localized(.shellJustSent)
                    : StudentStrings.replacing(
                      .shellWaited,
                      values: [
                        PendingBindViewModel.waitingDescription(
                          since: pending.submittedAt, now: tick.date)
                      ])
                )
                .font(.caption).foregroundStyle(Color.MeetPR.textMuted)
              }
            }
            Spacer()
            Image(systemName: "chevron.right")
          }
          .contentShape(.rect)
        }
        .buttonStyle(.plain)
      } else {
        Text(StudentStrings.localized(prompt)).font(.headline)
        GoldCTA(
          StudentStrings.localized(.shellConnectCoach), sub: nil, icon: .none,
          action: invitation.open)
      }
    }
    .padding(MeetPRSpacing.space4)
    .frame(maxWidth: .infinity)
    .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: MeetPRRadius.card))
    .padding(MeetPRSpacing.pageHorizontal)
  }
}

struct BindingBackButton: ToolbarContent {
  var disabled = false
  let action: () -> Void

  var body: some ToolbarContent {
    ToolbarItem(placement: .cancellationAction) {
      Button(StudentStrings.localized(.shellBack), systemImage: "chevron.backward", action: action)
        .disabled(disabled)
    }
  }
}

import ChatUI
import DesignSystem
import SwiftUI

/// Mounted for the lifetime of the student shell, including its conversation draft.
struct StudentCoachTab: View {
  let studentID: UUID
  let coordinator: StudentNotificationsCoordinator
  let isVisible: Bool
  let onOpenTraining: @MainActor () -> Void
  @State private var conversationID: UUID?
  @State private var failed = false
  @State private var didRefreshNotices = false
  @Environment(\.scenePhase) private var scenePhase

  var body: some View {
    NavigationStack {
      Group {
        if let conversationID, let chat = coordinator.chatContext {
          StudentBlackGoldChatView(
            conversationID: conversationID,
            coachName: coordinator.activeCoach?.coachDisplayName ?? "",
            coordinator: coordinator,
            currentUserID: chat.currentUserID,
            repository: chat.repository,
            inbox: chat.inbox,
            sendCoordinator: chat.sendCoordinator,
            setRefSharing: chat.setRefSharing,
            isVisible: isVisible,
            noticesReady: didRefreshNotices,
            onOpenTraining: onOpenTraining,
            dismiss: {})
        } else if failed {
          ContentUnavailableView {
            Label(StudentConversationOpenFailure.network.title, systemImage: "wifi.exclamationmark")
          } description: {
            Text(StudentConversationOpenFailure.network.message)
          } actions: {
            Button(StudentStrings.localized(.studentBlackGoldChatView013)) {
              Task { await openConversation() }
            }
          }
        } else {
          ProgressView()
        }
      }
      .hideNavigationBar()
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color.MeetPR.bgBase)
    }
    .task(id: isVisible && scenePhase == .active) {
      didRefreshNotices = false
      guard isVisible, scenePhase == .active else { return }
      while !Task.isCancelled {
        await coordinator.reload(studentID: studentID)
        guard !Task.isCancelled else { return }
        didRefreshNotices = true
        do { try await Task.sleep(for: .seconds(15)) } catch { return }
      }
    }
    .task(id: isVisible) {
      guard isVisible, conversationID == nil else { return }
      await openConversation()
    }
  }

  private func openConversation() async {
    failed = false
    switch await coordinator.openCoachConversation() {
    case .opened(let id): conversationID = id
    case .noActiveCoach, .bindRequired, .failed: failed = true
    }
  }
}

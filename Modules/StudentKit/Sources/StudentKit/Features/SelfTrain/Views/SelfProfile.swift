import DesignSystem
import RepositoryContracts
import SwiftUI

struct SelfProfile: View {
  let store: SelfTrainStore
  let name: String?
  let plans: any StudentPlanRepository
  let logs: any StudentTrainingLogRepository
  let logout: @MainActor () async -> Void
  @State private var export = false
  var body: some View {
    NavigationStack {
      ProfilePage(title: selfText("tab.profile")) {
        MeetPRMark.header
        Text(name ?? selfText("tab.profile")).font(.title.bold())
        NavigationLink {
          FeedbackFormView {}
        } label: {
          Label(selfText("profile.feedback"), systemImage: "message").padding().selfAction()
        }
        Button(selfText("profile.export")) { export = true }
        NavigationLink(selfText("profile.settings")) {
          ProfilePage(title: selfText("profile.settings")) {
            Toggle(
              StudentStrings.localized(.finishReminder),
              isOn: Binding(
                get: { !store.ledger.completeAll },
                set: { enabled in store.commit { $0.completeAll = !enabled } }))
            NavigationLink(selfText("profile.feedback")) { FeedbackFormView {} }
            ProfileSignOutButton(onLogout: logout)
          }
        }
        SelfModeRow()
      }
      .sheet(isPresented: $export) {
        ExportDataSheet(
          viewModel: ExportDataViewModel(logs: logs, plans: plans), studentID: store.student)
      }
    }
  }
}

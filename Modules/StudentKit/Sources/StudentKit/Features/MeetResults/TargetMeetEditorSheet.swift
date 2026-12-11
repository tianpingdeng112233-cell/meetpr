import SwiftUI

struct TargetMeetEditorSheet: View {
  let store: MeetResultStore
  @State private var model: MyProfileViewModel
  @Environment(\.dismiss) private var dismiss

  init(store: MeetResultStore) {
    self.store = store
    _model = State(initialValue: store.makeTargetEditorModel())
  }

  var body: some View {
    NavigationStack {
      Group {
        if model.state.profile != nil || model.state == .empty {
          ProfileCardEditView(
            kind: .competition, profile: model.state.profile, viewModel: model,
            onSaved: store.targetDidChange)
        } else {
          ProfileLoadingStatus(viewModel: model)
        }
      }
      .navigationTitle(ProfileCardKind.competition.title)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(meetText(.close), systemImage: "xmark") { dismiss() }
            .labelStyle(.iconOnly)
            .disabled(model.isSaving)
        }
      }
    }
    .interactiveDismissDisabled(model.isSaving)
    .task { await model.loadIfNeeded() }
  }
}

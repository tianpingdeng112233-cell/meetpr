import CoreModels
import DesignSystem
import SwiftUI

/// Build the catalog once when the source data changes. Selection stays local until completion.
struct ExercisePicker: View {
  enum Source {
    case loading
    case failed(retry: () -> Void)
    case ready(ExercisePickerCatalog)
  }

  let title: String
  let placeholder: String
  let emptyAction: String
  let actionTitle: (Int) -> String
  let source: Source
  /// While the text is empty the field shows `title`, so a caller can derive it from the selection.
  var editableTitle: Binding<String>?
  /// Replaces the close button, title and feedback row, for example on a tab page.
  var header: AnyView?
  var showsClose = true
  var bottomNavigationInset: CGFloat = 0
  let onComplete: ([Exercise]) -> Void
  let onClose: () -> Void
  let onFeedback: (String?) -> Void
  var onSelectionChange: (([UUID]) -> Void)?
  @State var state = ExercisePickerState()
  @State private var filters = false
  @State private var message: String?

  var body: some View {
    VStack(spacing: 0) {
      if let header { header } else { titleBar }
      HStack(spacing: 10) {
        Image(systemName: "magnifyingglass").foregroundStyle(Color.MeetPR.textSecondary)
        TextField(
          placeholder, text: $state.query,
          prompt: Text(placeholder).foregroundStyle(Color.MeetPR.textMuted)
        )
        .textFieldStyle(.plain)
        .autocorrectionDisabled()
        if !state.query.isEmpty {
          Button(StudentStrings.filterClearSearch, systemImage: "xmark") { state.query = "" }
            .labelStyle(.iconOnly).frame(width: 44, height: 44)
        }
      }.padding(.leading, 16).padding(.trailing, 6).frame(minHeight: 46)
        .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 16))
        .padding(.horizontal, 16).padding(.bottom, 10)
      switch source {
      case .loading:
        ProgressView().frame(maxHeight: .infinity)
      case .failed(let retry):
        Button(action: retry) {
          Text(StudentStrings.localized(.setSyncRetry)).padding().pickerCapsule()
        }.frame(maxHeight: .infinity)
      case .ready(let catalog):
        ExerciseBrowser(
          catalog: catalog, state: $state, filters: $filters, message: $message,
          emptyAction: emptyAction, actionTitle: actionTitle, showsClose: showsClose,
          onComplete: onComplete, onFeedback: onFeedback)
      }
    }
    .padding(.bottom, bottomNavigationInset)
    .onChange(of: state.selected) { _, ids in onSelectionChange?(ids) }
    .buttonStyle(.plain)
    .foregroundStyle(Color.MeetPR.textPrimary)
    .background(Color.MeetPR.bgBase.ignoresSafeArea())
    .overlay(alignment: .bottom) {
      if let message {
        Text(message).font(.subheadline).foregroundStyle(.white)
          .padding(.horizontal, 18).padding(.vertical, 12)
          .background(Color.MeetPR.surfaceFocus, in: .capsule)
          .padding(.bottom, bottomNavigationInset + 136).allowsHitTesting(false)
          .task(id: message) {
            AccessibilityNotification.Announcement(message).post()
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self.message = nil }
          }
      }
    }
  }

  private var titleBar: some View {
    HStack(spacing: 0) {
      ZStack(alignment: .leading) {
        Color.clear.frame(height: 44)
        if showsClose {
          Button(StudentStrings.localized(.calendarClose), systemImage: "xmark", action: onClose)
            .labelStyle(.iconOnly).frame(width: 44, height: 44)
            .background(Color.MeetPR.surfaceCard, in: .circle)
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
      if let editableTitle {
        HStack(spacing: 5) {
          TextField(
            title, text: editableTitle,
            prompt: Text(title).foregroundStyle(Color.MeetPR.textPrimary)
          )
          .multilineTextAlignment(.center).textFieldStyle(.plain)
          .font(.MeetPR.body(size: 17, weight: .bold)).fixedSize()
          Image(systemName: "pencil").font(.footnote.weight(.semibold))
            .foregroundStyle(Color.MeetPR.textMuted).accessibilityHidden(true)
        }.frame(minHeight: 44).layoutPriority(1)
      } else {
        Text(title).font(.MeetPR.body(size: 17, weight: .bold))
          .multilineTextAlignment(.center).layoutPriority(1)
      }
      Button {
        onFeedback(nil)
      } label: {
        HStack(spacing: 6) {
          Image(systemName: "exclamationmark.bubble")
          Text(String(localized: "profile.feedback", bundle: .module))
        }.font(.MeetPR.body(size: 15, weight: .semibold))
          .padding(.horizontal, 14).frame(minHeight: 44).pickerCapsule()
      }.frame(maxWidth: .infinity, alignment: .trailing)
    }.padding(.horizontal, 14).padding(.vertical, 10)
      // Three items share one row, and larger text would cut the last one off.
      .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
  }
}

private struct ExerciseBrowser: View {
  let catalog: ExercisePickerCatalog
  @Binding var state: ExercisePickerState
  @Binding var filters: Bool
  @Binding var message: String?
  let emptyAction: String
  let actionTitle: (Int) -> String
  let showsClose: Bool
  let onComplete: ([Exercise]) -> Void
  let onFeedback: (String?) -> Void
  @State private var matches: Set<UUID> = []
  @State private var completedQuery = ""

  var body: some View {
    let result = catalog.results(for: state, searchIDs: matches)
    let searching = !state.search.isEmpty && completedQuery != state.search
    VStack(spacing: 0) {
      ExerciseFilterBar(state: $state) { filters = true }
      Text(ExercisePickerCopy.count.counted(result.rows.count))
        .font(.MeetPR.body(size: 13)).foregroundStyle(Color.MeetPR.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18).padding(.bottom, 10)
      HStack(spacing: 0) {
        if state.search.isEmpty {
          ExerciseRail(
            result: result, frequent: !catalog.frequent.isEmpty, category: $state.category)
        }
        ScrollView {
          if searching {
            ProgressView().padding(.top, 56)
          } else if result.rows.isEmpty {
            ExercisePickerEmpty(state: $state, onFeedback: onFeedback)
          } else {
            LazyVStack(spacing: 0) {
              ForEach(result.rows) { exercise in
                ExercisePickerRow(
                  exercise: exercise, frequency: catalog.frequency[exercise.id, default: 0],
                  restriction: catalog.blocked[exercise.id],
                  selected: state.selected.contains(exercise.id)
                ) { message = state.toggle(exercise.id, in: catalog) }
              }
            }
          }
        }
        .id(
          ListPosition(
            category: result.category, query: state.search,
            equipment: state.equipment, pattern: state.pattern)
        )
        .scrollDismissesKeyboard(.interactively)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.MeetPR.surfaceCard)
      }
      if showsClose || !result.selected.isEmpty {
        ExerciseTray(
          selected: result.selected, emptyAction: emptyAction, actionTitle: actionTitle,
          remove: { message = state.toggle($0, in: catalog) }, onComplete: onComplete)
      }
    }
    .task(id: SearchInput(query: state.search, exercises: catalog.exercises)) {
      let query = state.search
      let found = query.isEmpty ? [] : await catalog.search(query)
      if !Task.isCancelled {
        matches = found
        completedQuery = query
      }
    }
    .sheet(isPresented: $filters) {
      ExerciseFilters(state: $state, catalog: catalog, matches: matches)
    }
  }

  private struct SearchInput: Equatable {
    let query: String
    let exercises: [Exercise]
  }

  private struct ListPosition: Hashable {
    let category: ExerciseCategory
    let query: String
    let equipment: Equipment?
    let pattern: MovementPattern?
  }
}

extension View {
  func pickerCapsule(active: Bool = true) -> some View {
    foregroundStyle(active ? Color.MeetPR.workoutActionText : Color.MeetPR.textDisabled)
      .background(active ? Color.MeetPR.workoutAction : Color.MeetPR.bgStack, in: .capsule)
      .overlay { Capsule().strokeBorder(active ? Color.MeetPR.gold500 : .clear, lineWidth: 1.3) }
  }
}

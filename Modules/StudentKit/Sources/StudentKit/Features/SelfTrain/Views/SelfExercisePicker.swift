import CoreModels
import DesignSystem
import SwiftUI

extension SelfTrainStore {
  func pickerCatalog(excluding ids: Set<UUID>) -> ExercisePickerCatalog {
    if let pickerCache, pickerCache.blocked == ids { return pickerCache.catalog }
    var frequency: [UUID: Int] = [:]
    for workout in ledger.history {
      for move in workout.performed { frequency[move.id, default: 0] += 1 }
    }
    let added = ExercisePickerCopy.added.text
    let restriction = ExercisePickerRestriction(subtitle: added, message: added)
    let catalog = ExercisePickerCatalog(
      Array(ledger.catalog.values), frequency: frequency,
      blocked: Dictionary(uniqueKeysWithValues: ids.map { ($0, restriction) }))
    pickerCache = (ids, catalog)
    return catalog
  }
}

struct SelfExercisePicker: View {
  let store: SelfTrainStore
  let request: SelfPickerRequest
  @ScaledMetric(relativeTo: .body) private var controlsHeight: CGFloat = 180
  @State private var name = ""
  @State private var selection: [UUID] = []
  @State private var feedback = false
  @State private var limit: String?
  @State private var missing: String?

  private var adding: Bool {
    switch request {
    case .add: true
    case .browse: store.active != nil
    default: false
    }
  }

  private var source: ExercisePicker.Source {
    let existing = adding ? Set(store.active?.exercises.map(\.id) ?? []) : []
    let catalog = store.pickerCatalog(excluding: existing)
    if !catalog.exercises.isEmpty { return .ready(catalog) }
    if store.loadingCatalog { return .loading }
    return .failed { Task { await store.loadCatalog() } }
  }

  var body: some View {
    let creating = request == .createDay
    let browsing = request == .browse
    let title =
      creating
      ? SelfStats.name(
        selection.compactMap { store.ledger.catalog[$0] }, number: store.ledger.days.count + 1)
      : selfText(browsing ? "tab.exercises" : "picker.title")
    ScrollView {
      ExercisePicker(
        title: title, placeholder: selfText("picker.search"),
        emptyAction: adding
          ? ExercisePickerCopy.joinEmpty.text
          : selfText(creating ? "picker.createEmpty" : "picker.startEmpty"),
        actionTitle: { count in
          if adding { return ExercisePickerCopy.join.counted(count) }
          return selfText(creating ? "picker.create" : "picker.start", ["n": String(count)])
        },
        source: source,
        editableTitle: creating
          ? Binding(get: { name }, set: { name = $0.selfLimited(SelfStats.nameLimit()) }) : nil,
        header: browsing
          ? AnyView(
            SelfLibraryHeader {
              missing = nil
              feedback = true
            }) : nil,
        showsClose: !browsing,
        onComplete: { exercises in
          if let message = store.selectionLimit(request, count: exercises.count) {
            limit = message
            return
          }
          store.enqueue {
            await store.acceptSelection(exercises.map(\.id), request: request, name: name)
            if !store.storageError { store.picker = nil }
          }
        },
        onClose: { store.picker = nil },
        onFeedback: { query in
          missing = query
          feedback = true
        },
        onSelectionChange: creating ? { selection = $0 } : nil
      )
      // Keep a usable list between the controls and selection tray. If
      // the keyboard leaves less room, the entire picker can scroll too.
      .containerRelativeFrame(.vertical) { height, _ in
        max(height, 220 + controlsHeight)
      }
    }
    .scrollBounceBehavior(.basedOnSize)
    .scrollDismissesKeyboard(.interactively)
    .background(Color.MeetPR.bgBase.ignoresSafeArea())
    .alert(
      limit ?? "",
      isPresented: Binding(
        get: { limit != nil }, set: { if !$0 { limit = nil } })
    ) { Button(StudentStrings.acknowledge) {} }
    .sheet(isPresented: $feedback) { SelfFeedback(missingExercise: missing) }
  }
}

struct SelfLibraryHeader: View {
  let feedback: () -> Void

  var body: some View {
    SelfFlexibleRow {
      VStack(alignment: .leading, spacing: 9) {
        MeetPRMark(height: 20)
        Text(selfText("tab.exercises")).font(.MeetPR.display(size: 32))
      }
      Spacer(minLength: 0)
      Button(action: feedback) {
        HStack(spacing: 6) {
          Image(systemName: "exclamationmark.bubble")
          Text(String(localized: "profile.feedback", bundle: .module))
        }.font(.MeetPR.body(size: 15, weight: .semibold))
          .padding(.horizontal, 14).frame(minHeight: 44).pickerCapsule()
      }
    }.fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 18).padding(.top, 4).padding(.bottom, 14)
  }
}

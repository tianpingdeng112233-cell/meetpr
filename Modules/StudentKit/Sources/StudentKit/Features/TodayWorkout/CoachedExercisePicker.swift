import CoreModels
import DesignSystem
import SwiftUI

extension StudentWorkoutLogs {
  private enum TrainingDay: Hashable {
    case plan(UUID)
    case date(Date, Int?, Int?)
  }

  func exerciseFrequency(
    days: [StudentPlanDay], calendar: Calendar,
    currentDay: UUID? = nil, drafts: [TodayWorkoutSetRowDraft] = []
  ) -> [UUID: Int] {
    let dayIDs = Set(days.map(\.id))
    let slots = Dictionary(
      days.flatMap { day in
        day.exercises.map { ($0.id, (day.id, $0)) }
      }, uniquingKeysWith: { first, _ in first })
    var seen = [UUID: Set<TrainingDay>]()
    for row in planned where !row.isWarmup && !row.assumed && row.filledBy == nil {
      let slot = slots[row.planExerciseID]
      guard row.completed || row.failed, let id = row.exerciseID ?? slot?.1.exercise.id,
        slot?.1.prescribedSets.first(where: { $0.setIndex == row.setIndex })?.setType != .warmup
      else { continue }
      let key =
        (row.planSessionID ?? slot?.0).map(TrainingDay.plan)
        ?? .date(row.loggedDay(calendar: calendar), row.planWeekNumber, row.planDayNumber)
      seen[id, default: []].insert(key)
    }
    for row in added where !row.assumed && (row.completed || row.failed) {
      let date = StudentSetLog.resolvedLoggedAt(
        serverLoggedAt: row.loggedAt,
        loggedDate: row.loggedDate, calendar: calendar)
      let key: TrainingDay
      if let session = row.planSessionID {
        key = .plan(session)
      } else if let owner = row.planDayID,
        dayIDs.contains(owner) || row.planWeekNumber == nil || row.planDayNumber == nil
      {
        key = .plan(owner)
      } else {
        key = .date(
          StudentSetLog.gymDay(of: date, calendar: calendar),
          row.planWeekNumber, row.planDayNumber)
      }
      seen[row.exerciseID, default: []].insert(key)
    }
    if let currentDay {
      for draft in drafts
      where draft.hasSavedRecord && !draft.isWarmup && !draft.assumed
        && draft.filledBy == nil && (draft.completed || draft.failed)
      {
        seen[draft.exerciseID, default: []].insert(.plan(currentDay))
      }
    }
    return seen.mapValues(\.count)
  }
}

struct CoachedPickerSnapshot: Sendable {
  let history: StudentWorkoutLogs?
  let planned: [StudentSetLog]
  let added: [StudentAddedSetLog]
  let queue: [PendingSetRecord]
  let days: [StudentPlanDay]
  let calendar: Calendar
  let currentDay: UUID?
  let drafts: [TodayWorkoutSetRowDraft]

  @concurrent func catalog(exercises: [Exercise], blocked: [UUID: ExercisePickerRestriction]) async
    -> ExercisePickerCatalog
  {
    let removed = Set(
      queue.compactMap { record -> UUID? in
        guard record.deleting, record.confirmedVideoID == nil,
          record.restoredAfterRefusal != true, record.videoRemovalError == nil
        else { return nil }
        return record.draft.loggedSetID
      })
    var records = StudentWorkoutLogs(
      planned: (history?.planned ?? []) + planned, added: (history?.added ?? []) + added)
    if !removed.isEmpty {
      records.planned.removeAll { removed.contains($0.id) }
      records.added.removeAll { removed.contains($0.id) }
    }
    let frequency = records.exerciseFrequency(
      days: days, calendar: calendar, currentDay: currentDay, drafts: drafts)
    return ExercisePickerCatalog(exercises, frequency: frequency, blocked: blocked)
  }
}

struct CoachedExercisePicker: View {
  let viewModel: TodayWorkoutViewModel
  let day: StudentPlanDay
  let addedIDs: Set<UUID>
  let finish: (UUID?) -> Void
  @State private var source = ExercisePicker.Source.loading
  @State private var attempt = 0
  @State private var feedback: String?
  @State private var failed = false

  var body: some View {
    ExercisePicker(
      title: StudentStrings.localized(.addedAddExercise),
      placeholder: StudentStrings.localized(.addedSearch),
      emptyAction: StudentStrings.localized(.pickerEmpty),
      actionTitle: { StudentStrings.replacing(.pickerAdd, values: [String($0)]) },
      source: source,
      onComplete: { exercises in
        guard let first = viewModel.addStudentExercises(exercises, dayID: day.id) else {
          failed = true
          return
        }
        finish(first)
      }, onClose: { finish(nil) },
      onFeedback: { query in
        feedback = query.map { StudentStrings.replacing(.pickerMissing, values: [$0]) } ?? ""
      }
    )
    .task(id: attempt) {
      source = .loading
      if let catalog = await viewModel.pickerCatalog(day: day, added: addedIDs) {
        source = .ready(catalog)
      } else {
        source = .failed { attempt += 1 }
      }
    }
    .alert(
      viewModel.actionErrorMessage ?? StudentStrings.localized(.allDayUnavailable),
      isPresented: $failed
    ) {
      Button(StudentStrings.localized(.weekDatesOk)) { viewModel.clearActionError() }
    }
    .sheet(isPresented: Binding(get: { feedback != nil }, set: { if !$0 { feedback = nil } })) {
      NavigationStack {
        FeedbackFormView(prefill: feedback ?? "") {}
          .toolbar {
            ToolbarItem(placement: .cancellationAction) {
              Button(StudentStrings.localized(.addedCancel)) { feedback = nil }
            }
          }
      }
    }
  }
}

struct TrainingAddButton: View {
  let title: StudentStrings.Key
  var wide = false
  var showsPlus = true
  var skipAction: DaySkipAction?
  private var skipStyle: Bool { skipAction != nil }
  let action: () -> Void
  @Environment(\.isEnabled) private var enabled

  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        if showsPlus { Image(systemName: "plus") }
        if skipAction == .request { Image(systemName: "forward.end") }
        Text(StudentStrings.localized(title).replacing("＋ ", with: ""))
          .fixedSize(horizontal: false, vertical: true)
      }
      .font(.MeetPR.body(size: wide ? 16 : (skipStyle ? 14 : 15), weight: .semibold))
      .padding(.leading, 13).padding(.trailing, 17).padding(.vertical, 5)
      .frame(maxWidth: wide ? .infinity : nil, minHeight: wide ? 50 : (skipStyle ? 36 : 40))
      .foregroundStyle(skipStyle ? Color.MeetPR.textPrimary : Color.MeetPR.goldText)
      .background(Color.MeetPR.surfaceCard, in: .capsule)
      .overlay {
        Capsule().strokeBorder(
          skipStyle ? Color.MeetPR.borderStrong : Color.MeetPR.gold500,
          lineWidth: skipStyle ? 1 : 1.3)
      }
      .frame(minHeight: 44).contentShape(.rect)
    }.buttonStyle(.plain).opacity(enabled ? 1 : 0.4)
  }
}

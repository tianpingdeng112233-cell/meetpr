import CoreModels
import DesignSystem
import SwiftUI

struct ExerciseTitleFrame: Equatable, Sendable {
  let id: UUID
  let frame: CGRect

  func needsScroll(in viewport: CGRect, dockTop: CGFloat?, panelTop: CGFloat? = nil) -> Bool {
    let bottom = min(viewport.maxY, dockTop ?? viewport.maxY, panelTop ?? viewport.maxY)
    return frame.minY < viewport.minY || frame.maxY > bottom
  }
}

struct ExerciseTitleKey: PreferenceKey {
  static let defaultValue: ExerciseTitleFrame? = nil

  static func reduce(value: inout ExerciseTitleFrame?, nextValue: () -> ExerciseTitleFrame?) {
    if let next = nextValue() { value = next }
  }
}

struct AllDaySheetView: View {
  let presentation: TodayWorkoutPresentation
  let viewModel: TodayWorkoutViewModel?
  let editable: Bool
  let today: Date
  let onVideo: (TodayWorkoutPresentation.Row) -> Void
  let onNote: (TodayWorkoutSetRowDraft) -> Void
  @State private var showsPicker = false
  @State private var pickerIsPresented = false
  @State private var removal: UUID?
  @State private var previewExpanded: UUID?

  private func warmup(for day: StudentPlanDay) -> PreTrainingWarmup? {
    if let viewModel { return viewModel.warmup(for: day) }
    return day.warmup
  }

  private func pickerDidDismiss() { pickerIsPresented = false }

  private var groups: [AllDayExercise] {
    viewModel?.allDaySheet
      ?? AllDayExercise.build(
        drafts: presentation.exercises.flatMap(\.rows).map(\.draft),
        collapsed: presentation.day.completedAt == nil ? [] : Set(presentation.exercises.map(\.id)))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.space4) {
      let day = presentation.day
      if day.exercises.contains(where: { !$0.prescribedSets.isEmpty }),
        let routine = warmup(for: day), !routine.isEmpty
      {
        WarmupEntry(
          presentation: WarmupPresentation(routine),
          animateCompletion: viewModel?.justFinishedWarmupID == day.id,
          consumeFeedback: { viewModel?.justFinishedWarmupID = nil },
          open: { viewModel?.showWarmup(for: day) }
        )
        .id(day.id)
        .padding(.horizontal, MeetPRSpacing.compactPageHorizontal - MeetPRSpacing.pageHorizontal)
      } else {
        AllDaySummary(
          isToday: presentation.day.id == viewModel?.defaultDayID
            || (viewModel?.defaultDayID == nil
              && Calendar.current.isDate(presentation.day.date, inSameDayAs: today)),
          day: presentation.day, planDays: viewModel?.planDays ?? [], exercises: groups.count,
          sets: groups.flatMap(\.rows).filter { !$0.isWarmup }.count, editable: editable)
      }
      ForEach(groups) { group in
        let exercise = presentation.exercises.first { $0.id == group.id }
        HStack(alignment: .top, spacing: MeetPRSpacing.point13) {
          ExerciseProgressBar(
            node: (viewModel?.currentDay ?? presentation.day).completedAt == nil
              ? group.node : .completed,
            progress: TrainingSetProgress(group.rows),
            backfill: presentation.day.completionSource == "backfill")
          AllDayExerciseBlock(
            group: group,
            note: exercise?.note ?? "",
            tempo: group.rows.first?.isStudentAdded == true ? nil : exercise?.tempo,
            expanded: viewModel.map { $0.expandedAllDayExerciseID == group.id }
              ?? (previewExpanded == group.id),
            hidesName: group.hidesName,
            viewModel: viewModel, editable: editable,
            onExpand: {
              if let viewModel {
                viewModel.toggleAllDayExpansion(group.id)
              } else {
                previewExpanded = previewExpanded == group.id ? nil : group.id
              }
            },
            onVideo: { draft in
              viewModel?.cancelExerciseAdvance()
              let row =
                presentation.exercises.flatMap(\.rows).first { $0.id == draft.id }
                ?? TodayWorkoutPresentation.Row(
                  id: draft.id,
                  stableIndex: viewModel?.currentDrafts?.firstIndex { $0.id == draft.id } ?? 0,
                  record: TodayWorkoutPresentation.record(
                    from: draft, index: SetDisplayNumber.number(for: draft), videoState: .none),
                  draft: draft, suggestionOutcome: nil)
              onVideo(row)
            },
            onNote: { draft in
              viewModel?.cancelExerciseAdvance()
              onNote(draft)
            },
            onRemove: { removal = group.rows.first?.exerciseID })
        }
        .id(group.id)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, MeetPRSpacing.compactPageHorizontal - MeetPRSpacing.pageHorizontal)
        .padding(.bottom, group.id == groups.last?.id ? 0 : MeetPRSpacing.point6)
      }
      if editable, let viewModel {
        Button(StudentStrings.localized(.addedAddExercise), systemImage: "plus") {
          showsPicker = true
          pickerIsPresented = true
        }
        .font(.MeetPR.body(size: MeetPRFontMetrics.size14))
        .foregroundStyle(Color.MeetPR.goldText)
        .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.minimumHitTarget)
        .disabled(
          groups.filter { $0.rows.first?.isStudentAdded == true }.count >= StudentAddedRows.limit
        )
        .accessibilityIdentifier("studentAdded.addExercise")
        .sheet(isPresented: $showsPicker, onDismiss: pickerDidDismiss) {
          StudentExercisePicker(
            viewModel: viewModel, day: presentation.day,
            addedIDs: Set(groups.flatMap(\.rows).filter(\.isStudentAdded).map(\.exerciseID)))
        }
      }
    }
    .scrollTargetLayout()
    .transformPreference(TrainingPresentationBlockedKey.self) {
      $0 = $0 || showsPicker || pickerIsPresented || removal != nil
    }
    .transaction(value: viewModel?.expandedAllDayExerciseID ?? previewExpanded) { transaction in
      transaction.animation = nil
      transaction.disablesAnimations = true
    }
    .confirmationDialog(
      StudentStrings.localized(.addedConfirmExercise),
      isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
      titleVisibility: .visible
    ) {
      Button(StudentStrings.localized(.addedRemove), role: .destructive) {
        if let removal { Task { await viewModel?.removeStudentExercise(exerciseID: removal) } }
      }
    }
  }
}

private struct AllDaySummary: View {
  let isToday: Bool
  let day: StudentPlanDay
  let planDays: [StudentPlanDay]
  let exercises: Int
  let sets: Int
  let editable: Bool

  var body: some View {
    HStack(alignment: .firstTextBaseline) {
      Text(
        StudentStrings.replacing(
          .allDaySummary,
          values: [
            isToday
              ? StudentStrings.localized(.allDayToday)
              : TrainingSequenceText.code(for: day, in: planDays),
            String(exercises),
          ])
      )
      .font(.MeetPR.body(size: MeetPRFontMetrics.size15, weight: .semibold))
      if !isToday, day.coachDate != nil {
        Text(WeekDateText.label(day.date))
          .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
          .foregroundStyle(Color.MeetPR.textSecondary)
      }
      Spacer(minLength: MeetPRSpacing.space2)
      if !editable {
        Text(StudentStrings.replacing(.allDaySetCount, values: [String(sets)]))
          .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
          .foregroundStyle(Color.MeetPR.textSecondary)
      }
    }
    .foregroundStyle(Color.MeetPR.textPrimary)
  }
}

import ChatUI
import CoreModels
import DesignSystem
import SwiftUI

@available(iOS 17.0, macOS 14.0, *)
struct HistoryEntriesView: View {
  let weeks: [TrainingHistoryViewModel.HistoryWeek]
  let logs: [StudentSetLog]
  @Binding var selectedExerciseName: String?
  var addedLogs: [StudentAddedSetLog] = []
  var catalog: [Exercise] = []
  @Environment(VideoAttachmentViewModel.self) private var uploads: VideoAttachmentViewModel?
  @Environment(CompletedVideoReplayModel.self) private var replay: CompletedVideoReplayModel?

  static func setLabel(forZeroBasedIndex setIndex: Int) -> String {
    StudentStrings.replacing(
      .historyEntriesView001, values: ["\(SetIndexDisplay.number(forZeroBasedIndex: setIndex))"])
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: MeetPRSpacing.base) {
        ExerciseFilterPicker(
          exerciseNames: exerciseNames,
          selectedExerciseName: $selectedExerciseName
        )

        ForEach(filteredWeeks) { week in
          VStack(alignment: .leading, spacing: MeetPRSpacing.md) {
            Text(StudentStrings.replacing(.historyEntriesView002, values: ["\(week.id)"]))
              .font(.MeetPR.display(size: MeetPRFontMetrics.size20))
              .foregroundStyle(Color.MeetPR.textPrimary)

            ForEach(week.days) { day in
              dayCard(day, logs: logs)
            }
          }
        }
      }
      .padding(MeetPRSpacing.md)
    }
    .scrollContentBackground(.hidden)
  }

  private var exerciseNames: [String] {
    let names = weeks.flatMap { week in
      week.days.flatMap { day in
        day.exercises.map { StudentExerciseName.display($0.exercise) }
      }
    }
    let addedIDs = Set(addedLogs.map(\.exerciseID))
    let addedNames = catalog.filter { addedIDs.contains($0.id) }.map {
      StudentExerciseName.display($0)
    }
    return Array(Set(names + addedNames)).sorted {
      $0.localizedStandardCompare($1) == .orderedAscending
    }
  }

  private var filteredWeeks: [TrainingHistoryViewModel.HistoryWeek] {
    guard let selectedExerciseName else { return weeks }
    return weeks.compactMap { week in
      let filteredDays = week.days.filter { day in
        day.exercises.contains {
          StudentExerciseName.display($0.exercise) == selectedExerciseName
        }
          || addedLogs.contains { log in
            log.planDayID == day.id
              && catalog.contains {
                $0.id == log.exerciseID && StudentExerciseName.display($0) == selectedExerciseName
              }
          }
      }
      guard !filteredDays.isEmpty else { return nil }
      return TrainingHistoryViewModel.HistoryWeek(id: week.id, days: filteredDays)
    }
  }

  private func dayCard(_ day: StudentPlanDay, logs: [StudentSetLog]) -> some View {
    let progress = StudentFormatting.completedCount(for: day, logs: logs)
    return VStack(alignment: .leading, spacing: MeetPRSpacing.md) {
      let failures = (replay?.local ?? []).filter {
        $0.trainingDate == day.scheduledDate && VideoDeliveryPresentation.hasFailure($0)
      }
      if !failures.isEmpty {
        VideoFailureBanner(count: failures.count, historical: true) {
          Task {
            for record in failures {
              await uploads?.retry(setLogID: record.setLogID) { attachment in
                pendingSetLogID(for: attachment, day: day)
              }
            }
          }
        }
      }
      HistoryDayHeader(day: day, progress: progress)

      if !day.exercises.isEmpty {
        ForEach(day.exercises) { exercise in
          exerciseBlock(exercise, logs: logs)
        }
      }
      StudentAddedHistoryRows(logs: addedLogs.filter { $0.planDayID == day.id }, catalog: catalog)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(MeetPRSpacing.md)
    .background(Color.MeetPR.surfaceCard)
    .overlay {
      RoundedRectangle(cornerRadius: MeetPRRadius.md)
        .stroke(Color.MeetPR.borderDefault, lineWidth: 1)
    }
    .clipShape(.rect(cornerRadius: MeetPRRadius.md))
  }

  private func pendingSetLogID(for record: VideoAttachment, day: StudentPlanDay) -> UUID? {
    let drafts = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: logs)
    if let draft = drafts.first(where: {
      record.awaitsSet(draftID: $0.id, trainingDate: day.scheduledDate, slot: $0.pendingVideoSlot)
    }) {
      return draft.loggedSetID
    }
    return addedLogs.first {
      $0.planDayID == day.id && $0.id == record.pendingDraftID
    }?.id
  }

  private func exerciseBlock(_ exercise: StudentPlanExercise, logs: [StudentSetLog]) -> some View {
    let reservesVideoSpace = TrainingHistoryVideoPresentation.reservesVideoSpace(
      setLogIDs: logs.filter { $0.planExerciseID == exercise.id }.map(\.id),
      videos: replay?.videos ?? [], local: replay?.local ?? [])
    return VStack(alignment: .leading, spacing: MeetPRSpacing.sm) {
      Divider().overlay(Color.MeetPR.borderDefault)
      Text(StudentExerciseName.display(exercise.exercise))
        .font(.MeetPR.body(size: MeetPRFontMetrics.size13, weight: .bold))
        .foregroundStyle(Color.MeetPR.textPrimary)

      if let note = exercise.historyNote() {
        CoachNotePill(note: note, background: Color.MeetPR.surfaceElevated)
      }

      ForEach(exercise.prescribedSets) { set in
        HistorySetRow(
          set: set,
          exerciseName: StudentExerciseName.display(exercise.exercise),
          log: logs.first { $0.planExerciseID == exercise.id && $0.setIndex == set.setIndex },
          reservesVideoSpace: reservesVideoSpace
        )
      }
      ForEach(
        logs.filter {
          $0.planExerciseID == exercise.id && $0.setIndex >= exercise.prescribedSets.count
        }
      ) { log in
        HistorySetRow(
          label: StudentStrings.localized(.addedExtra),
          result: StudentFormatting.result(
            weightKg: log.weightKg, reps: log.reps, rpe: log.rpe, actualRIR: log.actualRIR,
            setType: log.setType(in: exercise)),
          completed: log.completed, setLogID: log.id, setIndex: log.setIndex,
          reservesVideoSpace: reservesVideoSpace,
          badge: VideoBadgeInfo(
            exerciseName: StudentExerciseName.display(exercise.exercise),
            weightKg: log.weightKg.map { NSDecimalNumber(decimal: $0).doubleValue }, reps: log.reps,
            setType: log.setType(in: exercise),
            rpe: log.rpe.map { NSDecimalNumber(decimal: $0).doubleValue },
            setOrdinal: log.setIndex + 1)
        )
      }

    }
    .modifier(CompletedVideoHitRouting())
  }
}

@available(iOS 17.0, macOS 14.0, *)
private struct ExerciseFilterPicker: View {
  let exerciseNames: [String]
  @Binding var selectedExerciseName: String?

  @State private var showsSheet = false

  var body: some View {
    Button {
      showsSheet = true
    } label: {
      HStack {
        Text(StudentStrings.filterTitle)
          .font(.MeetPR.body(size: MeetPRFontMetrics.size13))
          .foregroundStyle(Color.MeetPR.textSecondary)
        Spacer()
        Text(selectedExerciseName ?? StudentStrings.filterAllExercises)
          .font(.MeetPR.body(size: MeetPRFontMetrics.size14, weight: .semibold))
          .foregroundStyle(Color.MeetPR.goldText)
        Image(systemName: "chevron.up.chevron.down")
          .font(.MeetPR.system(size: MeetPRFontMetrics.size11, weight: .semibold))
          .foregroundStyle(Color.MeetPR.textDim)
      }
      .padding(.horizontal, MeetPRSpacing.md)
      .padding(.vertical, MeetPRSpacing.sm)
      .frame(minHeight: MeetPRSpacing.minimumHitTarget)
      .background(Color.MeetPR.surfaceCard)
      .overlay {
        RoundedRectangle(cornerRadius: MeetPRRadius.md)
          .stroke(Color.MeetPR.borderDefault, lineWidth: 1)
      }
      .clipShape(.rect(cornerRadius: MeetPRRadius.md))
      .contentShape(Rectangle())
    }
    .accessibilityLabel(
      StudentStrings.filterAccessibilityLabel(
        selectedExerciseName ?? StudentStrings.filterAllExercises
      )
    )
    .sheet(isPresented: $showsSheet) {
      ExerciseFilterSheet(
        exerciseNames: exerciseNames,
        selectedExerciseName: $selectedExerciseName
      )
      .presentationDetents([.medium, .large])
    }
  }
}

/// Searchable exercise filter (David 2026-07-28): a flat menu stops scaling
/// once the history spans many exercises.
@available(iOS 17.0, macOS 14.0, *)
private struct ExerciseFilterSheet: View {
  let exerciseNames: [String]
  @Binding var selectedExerciseName: String?

  @Environment(\.dismiss) private var dismiss
  @State private var query = ""
  @FocusState private var searchFocused: Bool

  private var filteredNames: [String] {
    let trimmed = ExerciseSearchText.simplified(query.trimmingCharacters(in: .whitespaces))
    guard !trimmed.isEmpty else { return exerciseNames }
    return exerciseNames.filter {
      ExerciseSearchText.matches($0, query: trimmed)
    }
  }

  var body: some View {
    VStack(spacing: MeetPRSpacing.zero) {
      HStack(spacing: MeetPRSpacing.point9) {
        Image(systemName: "magnifyingglass")
          .font(.MeetPR.system(size: MeetPRFontMetrics.size14, weight: .semibold))
          .foregroundStyle(Color.MeetPR.textDim)
        TextField(StudentStrings.filterSearchPlaceholder, text: $query)
          .font(.MeetPR.body(size: MeetPRFontMetrics.size15))
          .foregroundStyle(Color.MeetPR.textPrimary)
          .tint(Color.MeetPR.gold500)
          .focused($searchFocused)
          .submitLabel(.done)
        if !query.isEmpty {
          Button {
            query = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
              .font(.MeetPR.system(size: MeetPRFontMetrics.size14))
              .foregroundStyle(Color.MeetPR.textDim)
              .frame(
                width: MeetPRSpacing.minimumHitTarget,
                height: MeetPRSpacing.minimumHitTarget
              )
              .contentShape(Rectangle())
          }
          .accessibilityLabel(StudentStrings.filterClearSearch)
        }
      }
      .padding(.horizontal, MeetPRSpacing.point14)
      .frame(minHeight: MeetPRSpacing.minimumHitTarget)
      .background(Color.MeetPR.surfaceCard)
      .clipShape(.rect(cornerRadius: MeetPRRadius.md))
      .overlay {
        RoundedRectangle(cornerRadius: MeetPRRadius.md)
          .stroke(Color.MeetPR.borderDefault, lineWidth: 1)
      }
      .padding(.horizontal, MeetPRSpacing.space4)
      .padding(.top, MeetPRSpacing.space4)
      .padding(.bottom, MeetPRSpacing.point10)

      ScrollView {
        LazyVStack(spacing: MeetPRSpacing.zero) {
          if query.trimmingCharacters(in: .whitespaces).isEmpty {
            filterRow(title: StudentStrings.filterAllExercises, value: nil)
          }
          ForEach(filteredNames, id: \.self) { name in
            filterRow(title: name, value: name)
          }
          if filteredNames.isEmpty {
            Text(StudentStrings.filterNoMatch(query))
              .font(.MeetPR.body(size: MeetPRFontMetrics.size13))
              .foregroundStyle(Color.MeetPR.textMuted)
              .frame(maxWidth: .infinity)
              .padding(.vertical, MeetPRSpacing.space5)
          }
        }
      }
    }
    .background(Color.MeetPR.bgBase.ignoresSafeArea())
    .onAppear { searchFocused = true }
  }

  private func filterRow(title: String, value: String?) -> some View {
    Button {
      selectedExerciseName = value
      dismiss()
    } label: {
      HStack {
        Text(title)
          .font(.MeetPR.body(size: MeetPRFontMetrics.size15, weight: .medium))
          .foregroundStyle(Color.MeetPR.textPrimary)
        Spacer()
        if selectedExerciseName == value {
          Image(systemName: "checkmark")
            .font(.MeetPR.system(size: MeetPRFontMetrics.size14, weight: .bold))
            .foregroundStyle(Color.MeetPR.gold500)
            .accessibilityHidden(true)
        }
      }
      .padding(.horizontal, MeetPRSpacing.space4)
      .frame(minHeight: MeetPRSpacing.point52)
      .contentShape(Rectangle())
    }
    .accessibilityAddTraits(selectedExerciseName == value ? [.isSelected] : [])
    .overlay(alignment: .bottom) {
      Rectangle()
        .fill(Color.MeetPR.borderHairline)
        .frame(height: 1)
        .padding(.leading, MeetPRSpacing.space4)
    }
  }
}

@available(iOS 17.0, macOS 14.0, *)
private struct HistoryDayHeader: View {
  let day: StudentPlanDay
  let progress: (completed: Int, total: Int)

  var body: some View {
    HStack(alignment: .firstTextBaseline) {
      VStack(alignment: .leading, spacing: 2) {
        Text(StudentFormatting.dayMonth(day.date))
          .font(.MeetPR.mono(size: MeetPRFontMetrics.size17, weight: .semibold))
          .foregroundStyle(Color.MeetPR.textPrimary)
        Text(StudentFormatting.weekday(day.date))
          .font(.MeetPR.body(size: MeetPRFontMetrics.size11, weight: .medium))
          .foregroundStyle(Color.MeetPR.textSecondary)
      }
      Spacer()
      if day.exercises.isEmpty {
        Text(StudentStrings.localized(.historyEntriesView003))
          .font(.MeetPR.body(size: MeetPRFontMetrics.size13))
          .foregroundStyle(Color.MeetPR.textMuted)
      } else {
        Text(
          StudentStrings.replacing(
            .historyEntriesView004, values: ["\(progress.completed)", "\(progress.total)"])
        )
        .font(.MeetPR.mono(size: MeetPRFontMetrics.size13))
        .foregroundStyle(progressColor)
      }
    }
  }

  private var progressColor: Color {
    progress.total > 0 && progress.completed == progress.total
      ? Color.MeetPR.success
      : Color.MeetPR.goldText
  }
}

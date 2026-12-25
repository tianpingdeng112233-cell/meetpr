import ChatUI
import CoreModels
import DesignSystem
import SwiftUI

struct AllDayExerciseBlock: View {
  let group: AllDayExercise
  let note: String
  let expanded: Bool
  let hidesName: Bool
  let viewModel: TodayWorkoutViewModel?
  let editable: Bool
  let onExpand: () -> Void
  let onVideo: (TodayWorkoutSetRowDraft) -> Void
  let onNote: (TodayWorkoutSetRowDraft) -> Void
  let onRemove: () -> Void
  @Environment(WorkoutKeypadSession.self) private var keypad: WorkoutKeypadSession?

  private var hasOpenSets: Bool {
    guard let viewModel, let day = viewModel.currentDay else { return false }
    return viewModel.openSetCount(for: day) > 0
  }

  var body: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.space2) {
      AllDayExerciseHeader(
        group: group, note: note, expanded: expanded, hidesName: hidesName,
        unit: viewModel?.onboardingProfile?.unitPreference ?? .kg,
        previousEffort: group.rows.first.flatMap { viewModel?.previousAllDayEffort(for: $0) },
        editable: editable || hasOpenSets,
        writing: viewModel?.allDayWriting == true,
        onExpand: onExpand,
        onComplete: { Task { _ = await viewModel?.toggleAllDayExercise(group.id) } }
      )
      .background {
        if expanded, viewModel?.exerciseScrollTarget == group.id {
          GeometryReader { proxy in
            Color.clear.preference(
              key: ExerciseTitleKey.self,
              value: ExerciseTitleFrame(id: group.id, frame: proxy.frame(in: .global)))
          }
        }
      }
      if expanded {
        if !note.isEmpty {
          ExerciseCoachNote(
            note: note,
            highlighted: group.node != .completed || viewModel?.finishingExerciseID == group.id)
        }
        if editable, let first = group.rows.first, !first.isStudentAdded {
          let atLimit = group.rows.filter(\.isWarmup).count >= 5
          HStack {
            Button {
              keypad?.dismiss()
              if let viewModel, let id = viewModel.addWarmupSet(exerciseID: group.id),
                let draft = viewModel.currentDrafts?.first(where: { $0.id == id })
              {
                keypad?.openAllDay(draft: draft, viewModel: viewModel, field: .weight)
              }
            } label: {
              Text(StudentStrings.localized(atLimit ? .warmupLimit : .warmupAdd))
                .font(Self.addRowFont)
                .foregroundStyle(atLimit ? Color.MeetPR.textMuted : Color.MeetPR.goldText)
            }
            .disabled(atLimit)
            .accessibilityIdentifier("allDay.addWarmup.\(group.id)")
            Spacer()
            noteButton(first)
          }
          .foregroundStyle(Color.MeetPR.goldText)
          .frame(minHeight: MeetPRSpacing.minimumHitTarget)
        }
        VStack(spacing: 0) {
          ForEach(group.rows) { draft in
            AllDaySetRow(
              draft: draft, viewModel: viewModel,
              editable: viewModel?.canWriteRow(draft) ?? editable, onVideo: { onVideo(draft) },
              exerciseRows: group.rows)
            if draft.prescribed.topSetDropKg != nil, let cue = draft.prescribed.visibleCoachNote {
              Text(cue)
                .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
                .foregroundStyle(Color.MeetPR.coachNoteText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, MeetPRSpacing.space2)
            }
            if draft.id != group.rows.last?.id { Divider().overlay(Color.MeetPR.borderSubtle) }
          }
        }
        .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 12))
        .clipShape(.rect(cornerRadius: 12))
        if editable, let first = group.rows.first {
          HStack {
            Button {
              if first.isStudentAdded {
                viewModel?.addStudentSet(exerciseID: first.exerciseID)
              } else {
                viewModel?.addExtraSet(exerciseID: group.id, copyLastVisible: true)
              }
            } label: {
              // Same look as "＋ 加热身组" (David 2026-11-18).
              Text("＋ " + StudentStrings.localized(.addedAddSet)).font(Self.addRowFont)
            }
            .disabled(
              first.isStudentAdded
                ? group.rows.count >= StudentAddedRows.limit
                : group.rows.filter { $0.isExtra && !$0.isWarmup }.count >= StudentAddedRows.limit)
            Spacer()
            // Planned exercises carry the note button on the warm-up row above.
            if first.isStudentAdded { noteButton(first) }
          }
          .font(.MeetPR.body(size: MeetPRFontMetrics.size13))
          .foregroundStyle(Color.MeetPR.goldText)
          .frame(minHeight: MeetPRSpacing.minimumHitTarget)
          if first.isStudentAdded {
            Button(StudentStrings.localized(.addedRemove), role: .destructive, action: onRemove)
              .font(.caption)
          }
        }
      }
    }
    .foregroundStyle(Color.MeetPR.textPrimary)
    .buttonStyle(.plain)
  }

  /// Shared by "＋ 加热身组" and "＋ 加一组".
  private static let addRowFont = Font.MeetPR.body(
    size: MeetPRFontMetrics.size13, weight: .semibold)

  private func noteButton(_ first: TodayWorkoutSetRowDraft) -> some View {
    Button {
      onNote(first)
    } label: {
      Image(systemName: "text.bubble")
        .font(.MeetPR.body(size: MeetPRFontMetrics.size13))
        .frame(width: MeetPRSpacing.minimumHitTarget, height: MeetPRSpacing.minimumHitTarget)
    }
    .accessibilityLabel(StudentStrings.localized(.allDayAskCoach))
    .onAppear { viewModel?.noteVisit(first)?.record("shown") }
    .accessibilityIdentifier("allDay.note.\(group.id)")
  }
}

private struct AllDayExerciseHeader: View {
  let group: AllDayExercise
  let note: String
  let expanded: Bool
  let hidesName: Bool
  let unit: UnitPreference
  let previousEffort: ActualEffortMode?
  let editable: Bool
  let writing: Bool
  let onExpand: () -> Void
  let onComplete: () -> Void

  var body: some View {
    let progress = TrainingSetProgress(group.rows)
    // Athletes missed notes hidden inside a collapsed exercise.
    let foldedNote = expanded ? "" : note
    let summary = AllDayExerciseSummary.build(
      rows: group.rows, unit: unit, previousEffort: previousEffort)
    Button(action: onExpand) {
      AllDayExerciseLabel(
        name: hidesName ? "" : name, note: foldedNote, completed: group.node == .completed,
        expanded: expanded, current: group.node == .current, progress: progress,
        summary: summary,
        trailing: editable ? MeetPRSpacing.minimumHitTarget + MeetPRSpacing.space2 : 0
      )
      .frame(minHeight: 48)
      .contentShape(.rect)
    }
    .accessibilityLabel(name)
    .accessibilityValue(spokenState(progress, note: foldedNote, summary: summary))
    .accessibilityIdentifier("allDay.expand.\(group.id)")
    .overlay(alignment: .topTrailing) {
      if editable {
        Button(action: onComplete) {
          Circle()
            .fill(group.node == .completed ? Color.MeetPR.success : Color.MeetPR.bgBase)
            .overlay {
              Circle().strokeBorder(
                Color.MeetPR.textSecondary,
                lineWidth: group.node == .completed ? 0 : 1.5)
              if group.node == .completed {
                Image(systemName: "checkmark").foregroundStyle(Color.MeetPR.inkOnCTAFill)
              }
            }
            .frame(width: 30, height: 30)
            .frame(width: MeetPRSpacing.minimumHitTarget, height: MeetPRSpacing.minimumHitTarget)
            .contentShape(.rect)
        }
        .disabled(writing)
        .accessibilityLabel(checkLabel)
        .accessibilityIdentifier("allDay.complete.\(group.id)")
      }
    }
  }

  private var checkLabel: String {
    guard group.node == .completed else { return StudentStrings.localized(.allDayFinishExercise) }
    if group.rows.first?.isStudentAdded == true {
      return StudentStrings.localized(.allDayUndoExercise)
    }
    return StudentStrings.localized(expanded ? .allDayCollapseExercise : .allDayExpandExercise)
  }

  private func spokenState(
    _ progress: TrainingSetProgress, note: String, summary: AllDayExerciseSummary
  ) -> String {
    var parts = progress.total > 0 ? [progress.spoken] : []
    parts.append(StudentStrings.localized(expanded ? .allDayExpanded : .allDayCollapsed))
    if !expanded, group.rows.contains(where: \.isBodyweightWorkSet) {
      let short = StudentStrings.localized(.bodyweightShort)
      let full = StudentStrings.localized(.loadTypeBodyweight)
      parts += summary.segments.compactMap {
        $0.load.isEmpty ? nil : $0.load.replacing(short, with: full)
      }
    }
    if !note.isEmpty { parts += [StudentStrings.localized(.exerciseCoach), note] }
    return StudentStrings.commaSeparated(parts)
  }

  private var name: String {
    let name = group.rows.first?.displayExerciseName ?? ""
    return name
      + (group.rows.first?.isStudentAdded == true
        ? " · " + StudentStrings.localized(.addedAdded) : "")
  }
}

private struct AllDayExerciseLabel: View {
  let name: String
  let note: String
  let completed: Bool
  let expanded: Bool
  let current: Bool
  let progress: TrainingSetProgress
  let summary: AllDayExerciseSummary
  /// Room for the check circle. The note starts below it and uses the full width.
  let trailing: CGFloat

  var body: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.space1) {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: MeetPRSpacing.space2) {
          ExerciseTitle(name: name, completed: completed)
          ExerciseCount(progress: progress, current: current, expanded: expanded)
        }
        VStack(alignment: .leading, spacing: MeetPRSpacing.space1) {
          ExerciseTitle(name: name, completed: completed)
          ExerciseCount(progress: progress, current: current, expanded: expanded)
        }
      }
      // With a note, this row fills the check circle's height so the note never sits under it.
      .frame(
        minHeight: note.isEmpty
          ? 30 : MeetPRSpacing.minimumHitTarget - MeetPRSpacing.space1 * 3
      )
      .padding(.trailing, trailing)
      if !note.isEmpty {
        ExerciseCoachNote(note: note, highlighted: false)
          .padding(.vertical, MeetPRSpacing.space1)
      }
      if !expanded { AllDaySummaryValues(summary: summary).padding(.trailing, trailing) }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, MeetPRSpacing.space1)
  }
}

private struct ExerciseTitle: View {
  let name: String
  let completed: Bool

  var body: some View {
    if !name.isEmpty {
      Text(name)
        .font(.MeetPR.body(size: MeetPRFontMetrics.size18, weight: .bold))
        .foregroundStyle(completed ? Color.MeetPR.textSecondary : Color.MeetPR.textPrimary)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

private struct ExerciseCount: View {
  let progress: TrainingSetProgress
  let current: Bool
  let expanded: Bool

  var body: some View {
    HStack(spacing: MeetPRSpacing.point6) {
      if progress.total > 0 {
        Text("\(progress.done)/\(progress.total)")
          .font(.MeetPR.body(size: MeetPRFontMetrics.size12, weight: .medium))
          .monospacedDigit()
          .foregroundStyle(current ? Color.MeetPR.goldText : Color.MeetPR.textMuted)
      }
      Image(systemName: expanded ? "chevron.up" : "chevron.down")
        .font(.MeetPR.system(size: MeetPRFontMetrics.size12))
        .foregroundStyle(Color.MeetPR.textMuted)
    }
    .fixedSize()
  }
}

private struct AllDaySummaryValues: View {
  let summary: AllDayExerciseSummary

  var body: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.space1) {
      ForEach(summary.segments.indices, id: \.self) { index in
        let segment = summary.segments[index]
        AllDaySummaryColumns {
          Text(segment.reps.isEmpty ? "—" : segment.reps)
            .foregroundStyle(
              segment.shortReps
                ? Color.MeetPR.danger
                : segment.repsChanged ? Color.MeetPR.goldText : Color.MeetPR.textPrimary
            )
            .accessibilityIdentifier("allDay.summary.reps.\(index)")
          AllDaySummaryText(value: segment.displayLoad)
            .foregroundStyle(
              segment.weightChanged ? Color.MeetPR.goldText : Color.MeetPR.textPrimary
            )
            .accessibilityIdentifier("allDay.summary.load.\(index)")
          AllDaySummaryText(
            value: (segment.effort == "—" ? "RPE —" : segment.effort).replacing(" / ", with: "/")
              .replacing("RPE ", with: "RPE\u{00a0}")
              .replacing("RIR ", with: "RIR\u{00a0}")
          )
          .foregroundStyle(Color.MeetPR.goldText)
          .accessibilityIdentifier("allDay.summary.effort.\(index)")
        }
        .font(.MeetPR.body(size: MeetPRFontMetrics.size13))
        .monospacedDigit()
        .multilineTextAlignment(.leading)
      }
    }
  }
}

private struct AllDaySummaryText: View {
  let value: String

  var body: some View {
    if value.contains("\n") {
      let lines = value.components(separatedBy: "\n")
      VStack(alignment: .leading, spacing: MeetPRSpacing.point2) {
        ForEach(lines.indices, id: \.self) { index in
          Text(lines[index])
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
      }
    } else {
      Text(value)
    }
  }
}

/// Every exercise receives the same column proportions, independent of its values.
private struct AllDaySummaryColumns: Layout {
  private let proportions: [CGFloat] = [0.87, 1.79, 1.34]
  private let spacing: CGFloat = MeetPRSpacing.space1

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let width = proposal.width ?? 300
    let widths = columnWidths(width)
    let height =
      zip(subviews, widths).map { view, width in
        view.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
      }.max() ?? 0
    return CGSize(width: width, height: height)
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    var x = bounds.minX
    for (view, width) in zip(subviews, columnWidths(bounds.width)) {
      view.place(
        at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
        proposal: ProposedViewSize(width: width, height: nil))
      x += width + spacing
    }
  }

  private func columnWidths(_ width: CGFloat) -> [CGFloat] {
    let available = max(0, width - spacing * 2)
    return proportions.map { available * $0 / proportions.reduce(0, +) }
  }
}

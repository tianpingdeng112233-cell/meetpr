import ChatUI
import CoreModels
import DesignSystem
import SwiftUI

struct AllDayExerciseBlock: View {
  let group: AllDayExercise
  let note: String
  var tempo: ExerciseTempo?
  let expanded: Bool
  let hidesName: Bool
  let viewModel: TodayWorkoutViewModel?
  let editable: Bool
  let onExpand: () -> Void
  let onVideo: (TodayWorkoutSetRowDraft) -> Void
  let onNote: (TodayWorkoutSetRowDraft) -> Void
  let onRemove: () -> Void
  @Environment(WorkoutKeypadSession.self) private var keypad: WorkoutKeypadSession?

  var body: some View {
    let highlighted =
      expanded && (group.node != .completed || viewModel?.finishingExerciseID == group.id)
    VStack(alignment: .leading, spacing: MeetPRSpacing.space2) {
      AllDayExerciseHeader(
        group: group, note: note, tempo: TempoPresentation(tempo),
        highlighted: highlighted, expanded: expanded, hidesName: hidesName,
        unit: viewModel?.onboardingProfile?.unitPreference ?? .kg,
        previousEffort: group.rows.first.flatMap { viewModel?.previousAllDayEffort(for: $0) },
        showsCheck: editable || viewModel?.showsCatchUpCheck(for: group) == true,
        canUndoAdded: editable && group.rows.first?.isStudentAdded == true,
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
          ExerciseCoachNote(note: note, highlighted: highlighted)
        }
        if editable, let first = group.rows.first, !first.isStudentAdded {
          let atLimit = group.rows.filter(\.isWarmup).count >= 5
          HStack {
            TrainingAddButton(title: atLimit ? .warmupLimit : .warmupAdd, showsPlus: !atLimit) {
              keypad?.dismiss()
              if let viewModel, let id = viewModel.addWarmupSet(exerciseID: group.id),
                let draft = viewModel.currentDrafts?.first(where: { $0.id == id })
              {
                keypad?.openAllDay(draft: draft, viewModel: viewModel, field: .weight)
              }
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
            TrainingAddButton(title: .addedAddSet) {
              if first.isStudentAdded {
                viewModel?.addStudentSet(exerciseID: first.exerciseID)
              } else {
                viewModel?.addExtraSet(exerciseID: group.id, copyLastVisible: true)
              }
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
  let tempo: TempoPresentation?
  let highlighted: Bool
  let expanded: Bool
  let hidesName: Bool
  let unit: UnitPreference
  let previousEffort: ActualEffortMode?
  let showsCheck: Bool
  let canUndoAdded: Bool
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
        name: hidesName ? "" : name, note: foldedNote, tempo: tempo,
        highlighted: highlighted, completed: group.node == .completed,
        expanded: expanded, current: group.node == .current, progress: progress,
        summary: summary,
        trailing: showsCheck ? MeetPRSpacing.minimumHitTarget + MeetPRSpacing.space2 : 0
      )
      .frame(minHeight: 48)
      .contentShape(.rect)
    }
    .accessibilityLabel(name)
    .accessibilityValue(
      group.spokenState(
        progress, tempo: tempo, expanded: expanded, note: foldedNote, summary: summary)
    )
    .accessibilityIdentifier("allDay.expand.\(group.id)")
    .overlay(alignment: .topTrailing) {
      if showsCheck {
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
    if canUndoAdded {
      return StudentStrings.localized(.allDayUndoExercise)
    }
    return StudentStrings.localized(expanded ? .allDayCollapseExercise : .allDayExpandExercise)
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
  let tempo: TempoPresentation?
  let highlighted: Bool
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
      // Keep the full-width cue below the check, including on catch-up days.
      .frame(
        minHeight: note.isEmpty && tempo == nil
          ? 30 : MeetPRSpacing.minimumHitTarget - MeetPRSpacing.space1 * 3
      )
      .padding(.trailing, trailing)
      if let tempo {
        ExerciseTempoRow(tempo: tempo, highlighted: highlighted)
          .padding(.top, trailing > 0 ? MeetPRSpacing.space1 : 0)
      }
      if !note.isEmpty {
        ExerciseCoachNote(note: note, highlighted: highlighted)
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
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    let wide = summary.segments.contains(where: \.showsFailureCapsule)
    VStack(alignment: .leading, spacing: MeetPRSpacing.space1) {
      ForEach(summary.segments.indices, id: \.self) { index in
        let segment = summary.segments[index]
        let layout =
          wide && size > .xLarge
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: MeetPRSpacing.space1))
          : AnyLayout(AllDaySummaryColumns(wideReps: wide))
        layout {
          Group {
            if segment.showsFailureCapsule {
              HStack(spacing: 1) {
                Text("\(segment.setCount)×")
                FailureCapsule()
              }.accessibilityElement(children: .ignore).accessibilityLabel(segment.reps)
            } else {
              Text(segment.reps.isEmpty ? "—" : segment.reps)
            }
          }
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
  let wideReps: Bool
  private var proportions: [CGFloat] { wideReps ? [1.22, 1.44, 1.34] : [0.87, 1.79, 1.34] }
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

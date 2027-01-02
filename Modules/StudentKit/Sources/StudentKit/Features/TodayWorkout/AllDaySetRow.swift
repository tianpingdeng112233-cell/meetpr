import CoreModels
import DesignSystem
import SwiftUI

struct AllDaySetRow: View {
  let draft: TodayWorkoutSetRowDraft
  let viewModel: TodayWorkoutViewModel?
  let editable: Bool
  let onVideo: () -> Void
  var exerciseRows: [TodayWorkoutSetRowDraft]?
  @Environment(WorkoutKeypadSession.self) private var keypad: WorkoutKeypadSession?
  @State private var showsRemoval = false
  @State private var videoRemoval: ConfirmedSetVideoRemoval?
  @State private var swipeTapState = AllDaySwipeDelete.TapState.idle
  @State private var swipeCloseRequest = 0
  @Environment(VideoAttachmentViewModel.self) private var uploads: VideoAttachmentViewModel?
  @Environment(CompletedVideoReplayModel.self) private var replay: CompletedVideoReplayModel?

  private var editing: Bool { keypad?.current?.rowID == draft.id }
  private var removable: Bool { draft.isExtra || draft.isStudentAdded }
  private var canSwipe: Bool {
    AllDaySwipeDelete.canSwipe(isRemovableRow: removable, editable: editable, editing: editing)
  }
  private var shortReps: Bool {
    guard !draft.prescribed.isFailure, let actual = draft.actualReps,
      let target = draft.prescribed.reps
    else { return false }
    return actual < target
  }

  private var camera: AllDaySetVideoButton {
    AllDaySetVideoButton(
      draft: draft, trainingDate: viewModel?.currentDay?.scheduledDate ?? .distantPast,
      editable: editable, dayCompleted: viewModel?.currentDay?.completedAt != nil,
      uploads: uploads, replay: replay, onEditVideo: onVideo)
  }

  var body: some View {
    let number = Text(
      draft.isWarmup
        ? StudentStrings.localized(.warmupBadge)
        : String(viewModel?.allDayDisplayNumber(for: draft) ?? SetDisplayNumber.number(for: draft))
    )
    .font(.MeetPR.mono(size: MeetPRFontMetrics.size12, weight: removable ? .bold : .semibold))
    .lineLimit(1)
    .minimumScaleFactor(0.75)
    .accessibilityIdentifier("todayWorkout.set.\(draft.id.uuidString).number")

    let unit = viewModel?.onboardingProfile?.unitPreference ?? .kg
    let suggestion = editable ? viewModel?.allDayWeightHint(for: draft) : nil
    let expanded = editing || suggestion != nil
    let hint = viewModel?.referenceHint(for: draft, unit: unit)
    HStack(spacing: MeetPRSpacing.zero) {
      if !draft.canCycleResult {
        number.foregroundStyle(Color.MeetPR.goldText)
          .frame(width: MeetPRSpacing.point48, height: MeetPRSpacing.point48)
      } else {
        Button {
          if editing, viewModel?.allDayWeightRange(for: draft, ignoringResult: true) != nil {
            keypad?.dismiss()
          }
          Task { await viewModel?.cycleSetResult(id: draft.id, keypad: keypad) }
        } label: {
          ZStack {
            if draft.needsTrainingResult && !draft.failed {
              Circle().strokeBorder(Color.MeetPR.textMuted, lineWidth: 1.8)
              number.foregroundStyle(Color.MeetPR.textSecondary)
            } else {
              Circle().fill(draft.failed ? Color.MeetPR.danger : Color.MeetPR.success)
              Image(systemName: draft.failed ? "xmark" : "checkmark")
                .font(.MeetPR.system(size: MeetPRFontMetrics.size15, weight: .bold))
                .foregroundStyle(Color.MeetPR.inkOnCTAFill)
            }
          }
          .frame(width: MeetPRSpacing.point28, height: MeetPRSpacing.point28)
          .frame(width: MeetPRSpacing.point48, height: MeetPRSpacing.point48)
          .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!editable)
        .accessibilityLabel(
          StudentStrings.localized(
            draft.failed ? .loadTypeUndo : draft.completed ? .setEntrySheet009 : .setEntrySheet012)
        )
        .accessibilityIdentifier("allDay.result.\(draft.id)")
      }
      if expanded {
        VStack(alignment: .leading, spacing: MeetPRSpacing.point2) {
          AllDayInlineEditor(
            draft: draft, viewModel: viewModel, keypad: keypad, suggestion: suggestion)
          if let hint = hint ?? draft.topSetHint {
            AllDayTarget(value: hint)
          } else if let target = draft.rangeLabel(unit: unit) {
            let effort = draft.prescribed.intensity.flatMap { intensity -> String? in
              if case .weightRange = intensity { return nil }
              return StudentFormatting.percentageAnchorText(draft.prescribed)
                ?? StudentFormatting.intensityText(intensity)
            }
            AllDayTarget(
              value: target + UnitDisplay.weightUnitSuffix(unit) + (effort.map { " · " + $0 } ?? "")
            )
          } else if let anchor = StudentFormatting.percentageAnchorText(draft.prescribed) {
            AllDayTarget(value: anchor)
          }
        }
      } else {
        VStack(alignment: .leading, spacing: MeetPRSpacing.zero) {
          AllDaySetValues(
            draft: draft, shortReps: shortReps,
            previousEffort: viewModel?.previousAllDayEffort(for: draft),
            unit: unit, editable: editable, onEdit: openEditor,
            exerciseRows: exerciseRows ?? viewModel?.currentDrafts ?? [],
            hasEditor: keypad?.current != nil
          )
          if let hint {
            Text(hint)
              .font(.MeetPR.body(size: MeetPRFontMetrics.size11))
              .foregroundStyle(Color.MeetPR.goldText)
              .fixedSize(horizontal: false, vertical: true)
              .padding(.bottom, MeetPRSpacing.space2)
          }
        }
      }
      if draft.isWarmup {
        Color.clear.frame(width: MeetPRSpacing.point56, height: MeetPRSpacing.point52)
      } else {
        camera
      }
    }
    .padding(.vertical, expanded ? MeetPRSpacing.space2 : 0)
    .frame(minHeight: MeetPRSpacing.point54)
    .background(
      editing
        ? Color.MeetPR.goldRGB.opacity(0.10)
        : shortReps ? Color.MeetPR.dangerSoft : Color.MeetPR.surfaceCard
    )
    .background(Color.MeetPR.surfaceCard)
    .modifier(
      AllDaySwipeDeleteModifier(
        enabled: canSwipe, rowID: draft.id, tapState: $swipeTapState,
        closeRequest: swipeCloseRequest, hint: editable ? viewModel?.swipeHint : nil
      ) { requestRemoval() }
    )
    .contextMenu {
      if editable, removable {
        Button(StudentStrings.localized(.addedRemove), role: .destructive) { requestRemoval() }
      }
    }
    .accessibilityAction(named: Text(StudentStrings.localized(.addedRemoveSet))) {
      if canSwipe { requestRemoval() }
    }
    .confirmationDialog(StudentStrings.localized(.addedConfirmSet), isPresented: $showsRemoval) {
      Button(StudentStrings.localized(.addedRemove), role: .destructive) {
        Task { _ = await viewModel?.removeStudentRow(id: draft.id) }
      }
    }
    .alert(
      StudentStrings.localized(.addedConfirmSetVideo),
      isPresented: Binding(get: { videoRemoval != nil }, set: { if !$0 { videoRemoval = nil } }),
      presenting: videoRemoval
    ) { removal in
      Button(StudentStrings.localized(.addedCancel), role: .cancel) {}
      Button(StudentStrings.localized(.addedRemoveTogether), role: .destructive) {
        Task {
          _ = await viewModel?.removeStudentRow(
            id: draft.id, withVideo: removal, manager: uploads?.manager)
        }
      }
    }
    .disabled(viewModel?.setSyncQueue?.isRemovingVideo(setID: draft.loggedSetID) == true)
    .trainingPresentationBlocked(showsRemoval || videoRemoval != nil)
  }

  private func requestRemoval() {
    guard draft.isExtra, !draft.isWarmup, camera.hasVideo else {
      showsRemoval = true
      return
    }
    if let removal = camera.deliveredVideoRemoval {
      videoRemoval = removal
    } else {
      viewModel?.showAddedVideoError()
    }
  }

  private func openEditor(_ field: MeetPRNumberPad.Field) {
    switch swipeTapState {
    case .dragging: return
    case .open:
      swipeCloseRequest += 1
      return
    case .idle: break
    }
    guard editable, let viewModel, let keypad else { return }
    viewModel.swipeHint.dismiss(for: draft.id)
    keypad.openAllDay(draft: draft, viewModel: viewModel, field: field)
  }
}

private struct AllDaySetValues: View {
  let draft: TodayWorkoutSetRowDraft
  let shortReps: Bool
  let previousEffort: ActualEffortMode?
  let unit: UnitPreference
  let editable: Bool
  let onEdit: (MeetPRNumberPad.Field) -> Void
  let exerciseRows: [TodayWorkoutSetRowDraft]
  let hasEditor: Bool
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    let stacked = draft.prescribed.isFailure && size > .xLarge
    let layout =
      stacked
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
      : AnyLayout(HStackLayout(spacing: 0))
    layout {
      let weight = AllDayWeightValue(
        draft: draft, unit: unit, editable: editable, exerciseRows: exerciseRows)
      let weightButton = Button {
        onEdit(.weight)
      } label: {
        weight
          .frame(maxWidth: .infinity, alignment: .leading)
          .frame(height: stacked ? nil : MeetPRSpacing.point48)
          .contentShape(.rect)
      }
      .accessibilityIdentifier("allDay.row.\(draft.id)")
      if weight.showsBodyweight {
        weightButton.accessibilityLabel(weight.spokenBodyweight)
      } else {
        weightButton
      }
      if draft.prescribed.isFailure {
        Button {
          onEdit(.reps)
        } label: {
          FailureRepsValue(
            count: draft.enteredReps, recorded: !draft.needsTrainingResult,
            current: editable && !hasEditor
              && exerciseRows.first {
                $0.planExerciseID == draft.planExerciseID && !$0.isWarmup && $0.needsTrainingResult
              }?.id == draft.id
          )
          .frame(width: stacked ? nil : 78, alignment: .leading).frame(minHeight: 48)
          .contentShape(.rect)
        }
        .accessibilityLabel(FailureRepsValue.spoken(draft.enteredReps))
        .accessibilityIdentifier("allDay.reps.\(draft.id)")
      } else {
        Button {
          onEdit(.reps)
        } label: {
          HStack(alignment: .firstTextBaseline, spacing: MeetPRSpacing.space1) {
            Text("×").foregroundStyle(Color.MeetPR.textSecondary)
            VStack(alignment: .leading, spacing: MeetPRSpacing.point2) {
              Text(repsText)
                .foregroundStyle(
                  shortReps
                    ? Color.MeetPR.danger
                    : repsChanged ? Color.MeetPR.goldText : Color.MeetPR.textPrimary)
              if repsChanged, let original = draft.prescribed.reps {
                AllDayOriginalValue(value: String(original))
              }
            }
          }
          .padding(.trailing, MeetPRSpacing.space1)
          .frame(width: MeetPRSpacing.point52, height: MeetPRSpacing.point48, alignment: .leading)
          .contentShape(.rect)
        }
        .accessibilityIdentifier("allDay.reps.\(draft.id)")
      }
      Button {
        onEdit(effortField)
      } label: {
        VStack(alignment: .leading, spacing: MeetPRSpacing.point2) {
          Text(effortText)
            .font(.MeetPR.body(size: MeetPRFontMetrics.size13))
            .foregroundStyle(
              draft.differsFromTargetEffort && !showsTargetAsEffort
                ? Color.MeetPR.goldText : Color.MeetPR.textSecondary)
          if !showsTargetAsEffort {
            if draft.differsFromTargetEffort, let originalEffort {
              AllDayOriginalValue(value: originalEffort)
            } else if case .rpeRange = draft.prescribed.intensity,
              draft.prescribed.weightRange != nil, let originalEffort
            {
              AllDayTarget(value: originalEffort)
            } else if case .percentage(let value) = draft.prescribed.intensity,
              draft.pendingAnchorText(unit: unit) == nil
            {
              let plain = StudentFormatting.decimal(value) + "%"
              AllDayTarget(
                value: draft.prescribed.allowsWeightSuggestion
                  ? plain : StudentFormatting.percentageAnchorText(draft.prescribed) ?? plain)
            }
          }
        }
        .frame(
          width: stacked ? nil : draft.prescribed.isFailure ? 60 : MeetPRSpacing.point64,
          height: stacked ? nil : MeetPRSpacing.point48, alignment: .leading
        )
        .contentShape(.rect)
      }
      .accessibilityIdentifier("allDay.effort.\(draft.id)")
    }
    .font(.MeetPR.body(size: MeetPRFontMetrics.size15, weight: .semibold))
    .monospacedDigit()
    .buttonStyle(.plain)
    .disabled(!editable)
    .lineLimit(1)
    .minimumScaleFactor(draft.prescribed.isFailure ? 0.55 : 0.7)
    .padding(.vertical, stacked ? MeetPRSpacing.space2 : 0)
  }

  private var effortField: MeetPRNumberPad.Field {
    draft.allDayEffortMode(previous: previousEffort) == .rir ? .rir : .rpe
  }

  private var repsChanged: Bool {
    !draft.prescribed.isFailure && draft.prescribed.reps != nil
      && draft.actualReps != draft.prescribed.reps
  }
  private var repsText: String {
    let actual = draft.actualReps.map(String.init) ?? "—"
    return shortReps ? actual + "/" + String(draft.prescribed.reps ?? 0) : actual
  }
  private var originalEffort: String? {
    switch draft.prescribed.intensity {
    case .rpe(let target): return "RPE \(StudentFormatting.decimal(target))"
    case .rir(let target): return "RIR \(target)"
    case .rpeRange(let low, let high):
      return "RPE \(StudentFormatting.decimal(low))–\(StudentFormatting.decimal(high))"
    default: return nil
    }
  }
  private var showsTargetAsEffort: Bool {
    guard draft.actualRIR == nil, draft.actualRPE == nil, originalEffort != nil else {
      return false
    }
    if draft.isBodyweightWorkSet { return !draft.completed && !draft.failed }
    guard !draft.hasRecordedResult else { return false }
    if case .rpeRange = draft.prescribed.intensity { return true }
    return draft.prescribed.weightRange != nil || draft.prescribed.isCanonicalBodyweight
  }

  private var effortText: String {
    if let rir = draft.actualRIR { return "RIR \(rir)" }
    if let rpe = draft.actualRPE { return "RPE \(StudentFormatting.decimal(rpe))" }
    if showsTargetAsEffort, let originalEffort { return originalEffort }
    return draft.emptyEffortMode(previous: previousEffort).label + " —"
  }
}

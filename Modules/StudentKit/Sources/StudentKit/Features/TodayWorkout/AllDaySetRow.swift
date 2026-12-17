import CoreModels
import DesignSystem
import SwiftUI

struct AllDaySetRow: View {
  let draft: TodayWorkoutSetRowDraft
  let viewModel: TodayWorkoutViewModel?
  let editable: Bool
  let onVideo: () -> Void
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
    guard let actual = draft.actualReps, let target = draft.prescribed.reps else { return false }
    return actual < target
  }

  private var camera: AllDaySetVideoButton {
    AllDaySetVideoButton(
      draft: draft, trainingDate: viewModel?.currentDay?.scheduledDate ?? .distantPast,
      editable: editable, uploads: uploads, replay: replay, onEditVideo: onVideo)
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

    HStack(spacing: MeetPRSpacing.zero) {
      if draft.isWarmup || removable {
        number.foregroundStyle(Color.MeetPR.goldText)
          .frame(width: MeetPRSpacing.point48, height: MeetPRSpacing.point48)
      } else {
        Button {
          Task { await viewModel?.cycleSetResult(id: draft.id) }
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
      if editing {
        AllDayInlineEditor(draft: draft, viewModel: viewModel, keypad: keypad)
        if case .percentage(let value) = draft.prescribed.intensity {
          AllDayPercentage(value: value)
        }
      } else {
        AllDaySetValues(
          draft: draft, shortReps: shortReps,
          previousEffort: viewModel?.previousAllDayEffort(for: draft),
          unit: viewModel?.onboardingProfile?.unitPreference ?? .kg,
          editable: editable, onEdit: openEditor
        )
      }
      if draft.isWarmup {
        Color.clear.frame(width: MeetPRSpacing.point48, height: MeetPRSpacing.point48)
      } else {
        camera
      }
    }
    .padding(.vertical, editing ? MeetPRSpacing.space2 : 0)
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
    .preference(
      key: TrainingPresentationBlockedKey.self, value: showsRemoval || videoRemoval != nil)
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

  var body: some View {
    HStack(spacing: MeetPRSpacing.zero) {
      Button {
        onEdit(.weight)
      } label: {
        HStack(alignment: .firstTextBaseline, spacing: MeetPRSpacing.space1) {
          Text(draft.actualWeight.map { UnitDisplay.weightText(kg: $0, unit: unit) } ?? "—")
            .foregroundStyle(
              weightChanged || (draft.isHistoryWeightPrefill == true && !draft.hasSavedRecord)
                ? Color.MeetPR.goldText : Color.MeetPR.textPrimary)
          if draft.actualWeight != nil {
            Text(UnitDisplay.weightUnitSuffix(unit))
              .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
              .foregroundStyle(Color.MeetPR.textSecondary)
          }
          if weightChanged, let original = draft.allDayComparisonWeight {
            AllDayOriginalValue(value: UnitDisplay.weightText(kg: original, unit: unit))
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: MeetPRSpacing.point48)
        .contentShape(.rect)
      }
      .accessibilityIdentifier("allDay.row.\(draft.id)")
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
        .frame(width: MeetPRSpacing.point52, height: MeetPRSpacing.point48, alignment: .leading)
        .contentShape(.rect)
      }
      .accessibilityIdentifier("allDay.reps.\(draft.id)")
      Button {
        onEdit(effortField)
      } label: {
        VStack(alignment: .leading, spacing: MeetPRSpacing.point2) {
          Text(effortText)
            .font(.MeetPR.body(size: MeetPRFontMetrics.size13))
            .foregroundStyle(
              effortChanged ? Color.MeetPR.goldText : Color.MeetPR.textSecondary)
          if effortChanged, let originalEffort {
            AllDayOriginalValue(value: originalEffort)
          } else if case .percentage(let value) = draft.prescribed.intensity {
            AllDayPercentage(value: value)
          }
        }
        .frame(width: MeetPRSpacing.point64, height: MeetPRSpacing.point48, alignment: .leading)
        .contentShape(.rect)
      }
      .accessibilityIdentifier("allDay.effort.\(draft.id)")
    }
    .font(.MeetPR.body(size: MeetPRFontMetrics.size15, weight: .semibold))
    .monospacedDigit()
    .buttonStyle(.plain)
    .disabled(!editable)
    .lineLimit(1)
    .minimumScaleFactor(0.7)
  }

  private var effortField: MeetPRNumberPad.Field {
    draft.allDayEffortMode(previous: previousEffort) == .rir ? .rir : .rpe
  }

  private var weightChanged: Bool {
    draft.allDayComparisonWeight != nil && draft.actualWeight != draft.allDayComparisonWeight
  }
  private var repsChanged: Bool {
    draft.prescribed.reps != nil && draft.actualReps != draft.prescribed.reps
  }
  private var repsText: String {
    let actual = draft.actualReps.map(String.init) ?? "—"
    return shortReps ? actual + "/" + String(draft.prescribed.reps ?? 0) : actual
  }
  private var effortChanged: Bool {
    switch draft.prescribed.intensity {
    case .rir(let target):
      return draft.actualRIR != target || draft.actualRPE != nil
    case .rpeRange(let low, let high):
      guard let actual = draft.actualRPE, draft.actualRIR == nil else { return true }
      return actual < low || actual > high
    default:
      return draft.actualRPE != draft.prescribed.rpe || draft.actualRIR != nil
    }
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
  private var effortText: String {
    if let rir = draft.actualRIR { return "RIR \(rir)" }
    if let rpe = draft.actualRPE { return "RPE \(StudentFormatting.decimal(rpe))" }
    return draft.emptyEffortMode(previous: previousEffort).label + " —"
  }
}

private struct AllDayInlineEditor: View {
  let draft: TodayWorkoutSetRowDraft
  let viewModel: TodayWorkoutViewModel?
  let keypad: WorkoutKeypadSession?

  var body: some View {
    let effort: MeetPRNumberPad.Field =
      keypad?.effortField(for: draft.id)
      ?? (draft.allDayEffortMode(previous: viewModel?.previousAllDayEffort(for: draft)) == .rir
        ? .rir : .rpe)
    let cells: [WorkoutKeypadCell] = WorkoutKeypadCell.allDayCells(
      draft: draft, unit: viewModel?.onboardingProfile?.unitPreference ?? .kg,
      effortOverride: effort)
    HStack(spacing: MeetPRSpacing.space2) {
      ForEach(cells) { cell in
        let selected: Bool = keypad?.current?.id == cell.id
        let value: String? = selected ? keypad?.previewText : cell.value
        let displayValue: String = value.flatMap { $0.isEmpty ? nil : $0 } ?? "—"
        VStack(alignment: .leading, spacing: MeetPRSpacing.space1) {
          HStack(spacing: MeetPRSpacing.space2) {
            Button {
              switchEffort(cell.field == .rir ? .rpe : .rir)
            } label: {
              HStack(spacing: 0) {
                Text(cell.fieldTitle + (cell.field == .weight ? " " + (cell.unit ?? "kg") : ""))
                if draft.isAccessory, cell.field == .rpe || cell.field == .rir {
                  Image(systemName: "chevron.down")
                }
              }
              .font(.MeetPR.body(size: MeetPRFontMetrics.size11))
              .foregroundStyle(Color.MeetPR.textSecondary)
            }
            .buttonStyle(.plain)
            .disabled(!draft.isAccessory || (cell.field != .rpe && cell.field != .rir))
            .accessibilityIdentifier("allDay.label.\(draft.id).\(cell.field)")
            if cell.field == .rpe || cell.field == .rir {
              EffortExplainerButton(kind: cell.field == .rir ? .rir : .rpe, isInlineHeader: true)
            }
          }
          Button {
            if let viewModel {
              keypad?.openAllDay(draft: draft, viewModel: viewModel, field: cell.field)
            }
          } label: {
            HStack(alignment: .firstTextBaseline, spacing: MeetPRSpacing.space1) {
              Text(displayValue)
                .font(.MeetPR.mono(size: MeetPRFontMetrics.size15, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(
                  cell.field == .weight && draft.isHistoryWeightPrefill == true
                    && !draft.hasSavedRecord
                    ? Color.MeetPR.goldText : Color.MeetPR.textPrimary)
              if cell.field == .weight, draft.isHistoryWeightPrefill == true, !draft.hasSavedRecord
              {
                Text(StudentStrings.localized(.accessoryLast))
                  .font(.MeetPR.body(size: MeetPRFontMetrics.size10))
                  .foregroundStyle(Color.MeetPR.goldText)
                  .fixedSize()
                  .accessibilityIdentifier("allDay.previousWeight.\(draft.id)")
              }
            }
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .padding(.horizontal, MeetPRSpacing.space2)
            .background(Color.MeetPR.bgBase, in: .rect(cornerRadius: 8))
            .overlay {
              RoundedRectangle(cornerRadius: 8)
                .strokeBorder(
                  keypad?.current?.id == cell.id ? Color.MeetPR.gold500 : Color.MeetPR.borderStrong)
            }
            .background {
              if keypad?.current?.id == cell.id {
                RoundedRectangle(cornerRadius: 10).fill(Color.MeetPR.goldRGB.opacity(0.16)).padding(
                  -2)
              }
            }
          }
          .buttonStyle(.plain)
          .accessibilityLabel(
            cell.fieldTitle + (cell.field == .weight ? " " + (cell.unit ?? "kg") : "")
          )
          .accessibilityValue(
            value ?? "—"
          )
          .accessibilityIdentifier("allDay.cell.\(draft.id).\(cell.field)")
        }
        .frame(maxWidth: cell.field == .weight ? .infinity : 62)
      }
    }
  }
  private func switchEffort(_ field: MeetPRNumberPad.Field) {
    guard let viewModel else { return }
    keypad?.openAllDay(draft: draft, viewModel: viewModel, field: field)
    viewModel.rememberAllDayEffort(field == .rir ? .rir : .rpe, for: draft)
  }

}

private struct AllDayPercentage: View {
  let value: Decimal
  var body: some View {
    Text(StudentFormatting.decimal(value) + "%")
      .font(.MeetPR.body(size: MeetPRFontMetrics.size11))
      .foregroundStyle(Color.MeetPR.textSecondary)
  }
}

private struct AllDayOriginalValue: View {
  let value: String
  var body: some View {
    Text(StudentStrings.replacing(.allDayOriginal, values: [value]))
      .font(.MeetPR.body(size: MeetPRFontMetrics.size10))
      .foregroundStyle(Color.MeetPR.textSecondary)
  }
}

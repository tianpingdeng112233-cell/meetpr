import ChatUI
// swiftlint:disable file_length function_parameter_count type_body_length
import CoreModels
import DesignSystem
import Foundation
import SwiftUI

/// Full-screen set entry translated from the black-gold v3 SetEntry contract.
///
/// Persistence, video attachment, analytics, rest-timer and PR behavior remain
/// owned by their existing view models. This view only owns the transient values
/// shown while a set is being edited.
@available(iOS 17.0, macOS 14.0, *)
struct SetEntrySheet: View {
  let rowIndex: Int
  let draft: TodayWorkoutViewModel.SetRowDraft
  let setNumber: Int
  let viewModel: TodayWorkoutViewModel
  let studentID: UUID?
  let trainingDate: Date
  let videoViewModel: VideoAttachmentViewModel?
  let scrollToVideo: Bool
  @Environment(\.dismiss) private var dismiss

  @State var suggestionOutcomeSnapshot: SetWeightSuggestionOutcome
  @State private var weightText: String
  @State private var repsText: String
  @State private var rpeText: String
  @State private var effortMode: ActualEffortMode
  @State private var activeNumberPad: MeetPRNumberPad.Field?
  @State private var numberPadEdit: SetEntryNumberPadEdit?
  @State private var focusedField: SetEntryNumberField?
  @State var collarOn: Bool
  @State var isAutomaticWeight: Bool
  @State private var videoPlayback = SetEntryVideoPlayer()
  @State private var showsRPEPlaceholder: Bool
  @State private var attemptedCompletion = false

  var weightValue: Decimal { SetEntryValue.weight(from: weightText) }
  private var enteredLoadTypeWeight: Decimal? {
    var row = AccessoryRow(draft: draft, previous: nil, unit: .kg)
    row.input.weight = weightText
    return row.weightKg
  }
  /// Barbell lifts floor at the empty bar (20kg); accessories go down to 0.
  private var weightFloor: Decimal { draft.isAccessory ? 0 : 20 }
  private var repsValue: Int { SetEntryValue.reps(from: repsText) }
  private var rpeValue: Decimal { SetEntryValue.rpe(from: rpeText) }

  init(
    rowIndex: Int,
    draft: TodayWorkoutViewModel.SetRowDraft,
    setNumber: Int,
    viewModel: TodayWorkoutViewModel,
    studentID: UUID? = nil,
    trainingDate: Date = Date(),
    videoViewModel: VideoAttachmentViewModel? = nil,
    scrollToVideo: Bool = false
  ) {
    self.rowIndex = rowIndex
    self.draft = draft
    self.setNumber = setNumber
    self.viewModel = viewModel
    self.studentID = studentID
    self.trainingDate = trainingDate
    self.videoViewModel = videoViewModel
    self.scrollToVideo = scrollToVideo
    _collarOn = State(initialValue: SetEntryPlateMath.defaultCollarOn)

    // Camera and picker presentations can recreate the cover. Re-seed from the
    // live, stable-id matched draft so flushed edits survive that churn.
    let seed = viewModel.currentDrafts?.first(where: { $0.id == draft.id }) ?? draft
    let suggestionOutcome = viewModel.weightSuggestionOutcome(forSetID: seed.id)
    _suggestionOutcomeSnapshot = State(initialValue: suggestionOutcome)
    _isAutomaticWeight = State(
      initialValue: seed.actualWeight == nil
        && seed.prescribed.weightKg == nil
        && suggestionOutcome.percentageSource != nil
    )
    _showsRPEPlaceholder = State(
      initialValue: seed.prescribed.initialRPE == nil && seed.videoBadgeRPE == nil)
    let weight: Decimal?
    if seed.isExtra || seed.prescribed.hasUnspecifiedLoad {
      weight = seed.actualWeight ?? (seed.prescribed.isBodyweight ? 0 : nil)
    } else if seed.prescribed.isLegacyPrescription {
      // Pre-072 chain, unchanged for legacy rows: barbell lifts floor at the
      // empty bar (20kg); accessories legitimately go below, down to 0.
      let weightFloor: Decimal = draft.isAccessory ? 0 : 20
      weight = max(
        weightFloor,
        seed.actualWeight ?? seed.prescribed.weightKg ?? suggestionOutcome.suggestion?.weightKg
          ?? weightFloor
      )
    } else {
      // New-form rows never invent a number: no prescribed/actual/suggested
      // weight leaves the field empty and the complete button disabled.
      weight =
        seed.actualWeight ?? seed.prescribed.weightKg ?? suggestionOutcome.suggestion?.weightKg
    }
    let reps = seed.logReps
    let effortRow = AccessoryRow(draft: seed, previous: nil, unit: .kg)
    _effortMode = State(initialValue: effortRow.input.effortMode)
    let rpe = seed.actualRPE ?? seed.prescribed.rpe ?? 8
    _weightText = State(initialValue: weight.map(SetEntryValue.text) ?? "")
    _repsText = State(
      initialValue: seed.prescribed.isFailure
        ? seed.enteredReps.map(String.init) ?? "" : reps.formatted())
    _rpeText = State(
      initialValue: seed.isAccessory
        ? effortRow.input.rpe
        : seed.isExtra || seed.prescribed.loadMode == .bodyweight
          || seed.prescribed.loadMode == .freeWeight || seed.prescribed.weightRange != nil
          ? seed.actualRPE.map(SetEntryValue.text) ?? ""
          : SetEntryValue.text(SetEntryValue.snapRPE(rpe)))
  }

  var body: some View {
    VStack(spacing: MeetPRSpacing.zero) {
      navigationBar

      ScrollView {
        VStack(spacing: MeetPRSpacing.zero) {
          if draft.allowsPlateLoadingGuidance {
            plateSection
          }

          VStack(spacing: MeetPRSpacing.space3) {
            VStack(spacing: MeetPRSpacing.space2) {
              if draft.prescribed.hasUnspecifiedLoad {
                LoadTypeWeightInput(
                  text: $weightText, isBodyweight: draft.prescribed.isBodyweight,
                  invalid: attemptedCompletion && enteredLoadTypeWeight == nil)
              } else {
                numberStepper(
                  label: StudentStrings.localized(.setEntrySheet001),
                  annotation: "± 2.5",
                  value: weightText,
                  unit: "KG",
                  isAutomatic: isAutomaticWeight,
                  onDecrement: {
                    updateWeight(max(weightFloor, weightValue - Decimal(25) / 10))
                  },
                  onIncrement: {
                    updateWeight(weightValue + Decimal(25) / 10)
                  },
                  onOpenPad: { openNumberPad(.weight) }
                )
              }

              if draft.prescribed.hasExplicitAnchor {
                if let hint = viewModel.referenceHint(
                  for: draft, unit: viewModel.onboardingProfile?.unitPreference ?? .kg)
                {
                  AllDayTarget(value: hint)
                }
              } else if let annotation = suggestionOutcomeSnapshot.suggestion?.percentageAnnotation
              {
                Text(annotation)
                  .font(Font.MeetPR.caption)
                  .foregroundStyle(Color.MeetPR.textSecondary)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .lineLimit(1)
                  .minimumScaleFactor(0.85)
                  .accessibilityIdentifier("setEntry.weightSuggestionSource")
              } else if let reason = suggestionOutcomeSnapshot.unavailableReason,
                reason.isPercentageResolutionReason
              {
                Text(reason.message)
                  .font(Font.MeetPR.caption)
                  .foregroundStyle(Color.MeetPR.textSecondary)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .lineLimit(1)
                  .minimumScaleFactor(0.85)
                  .accessibilityIdentifier("setEntry.weightSuggestionUnavailable")
              } else if let reason = suggestionOutcomeSnapshot.unavailableReason {
                Text(StudentStrings.replacing(.setEntrySheet002, values: ["\(reason.message)"]))
                  .font(Font.MeetPR.caption)
                  .foregroundStyle(Color.MeetPR.textSecondary)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .lineLimit(1)
                  .minimumScaleFactor(0.85)
                  .accessibilityIdentifier("setEntry.weightSuggestionUnavailable")
              }
            }

            numberStepper(
              label: StudentStrings.localized(.setEntrySheet003),
              annotation: "± 1",
              value: repsText,
              unit: StudentStrings.localized(.setEntrySheet004),
              onDecrement: {
                repsText =
                  RepCountInput(
                    max(0, repsValue - 1).formatted(), allowsEmpty: draft.prescribed.isFailure
                  ).text
              },
              onIncrement: { repsText = (repsValue + 1).formatted() },
              onOpenPad: { openNumberPad(.reps) }
            )

            rpeSection

            if let videoViewModel, let studentID {
              VideoAttachmentSection(
                draftID: draft.id, target: draft.submissionTarget,
                slot: draft.pendingVideoSlot,
                studentID: studentID,
                trainingDate: trainingDate,
                videoViewModel: videoViewModel,
                badge: videoBadge,
                playback: videoPlayback,
                initialSetLogID: liveDraft.loggedSetID,
                resolveSetLogID: {
                  syncDraftEdits()
                  return await viewModel.resolveVideoSetLogID(
                    draftID: draft.id, trainingDate: trainingDate)
                },
                onWillPick: { syncDraftEdits() }
              )
              .id("setEntry.video")
            }
          }
          .padding(.top, draft.allowsPlateLoadingGuidance ? MeetPRSpacing.point6 : 0)
        }
        .padding(.horizontal, MeetPRSpacing.space4)
        .padding(.bottom, MeetPRSpacing.space4)
      }
      .defaultScrollAnchor(scrollToVideo ? .bottom : .top)
      .scrollIndicators(.hidden)

      footer
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color.MeetPR.bgBase.ignoresSafeArea())
    .interactiveDismissDisabled(videoPlayback.state.isExpanded)
    .onDisappear { videoPlayback.stop() }
    .modifier(SetEntryErrorAlert(viewModel: viewModel))
    .modifier(
      SetEntryAnalyticsModifier(
        weightText: weightText,
        repsText: repsText,
        rpeText: rpeText,
        focusedField: focusedField
      )
    )
    .accessibilityHidden(videoPlayback.state.isExpanded)
    .overlay {
      if let activeNumberPad {
        numberPadOverlay(field: activeNumberPad)
          .zIndex(1)
      }
      if videoPlayback.state.isExpanded, let videoViewModel {
        SetEntryVideoPlayerView(playback: videoPlayback, badge: videoBadge) {
          Task {
            await videoPlayback.retry { attachmentID in
              try await videoViewModel.freshRemotePlaybackURL(attachmentID: attachmentID)
            }
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .zIndex(2)
      }
    }
  }

  // MARK: - Navigation

  private var navigationBar: some View {
    ZStack {
      Text(
        StudentStrings.replacing(
          .setEntrySheet005,
          values: ["\(draft.displayExerciseName)", "\(setNumber)"]
        )
      )
      .font(.MeetPR.body(size: MeetPRFontMetrics.size17, weight: .semibold))
      .foregroundStyle(Color.MeetPR.textPrimary)
      .lineLimit(1)
      .padding(.horizontal, 88)

      HStack {
        Button {
          SetEntryAnalytics.trackCancel()
          dismiss()
        } label: {
          HStack(spacing: MeetPRSpacing.point3) {
            Image(systemName: "chevron.left")
              .font(.system(size: MeetPRFontMetrics.size18, weight: .semibold))
            Text(StudentStrings.localized(.setEntrySheet006))
              .font(.MeetPR.body(size: MeetPRFontMetrics.size17))
          }
          .foregroundStyle(Color.MeetPR.textPrimary)
          .frame(minHeight: MeetPRSpacing.minimumHitTarget)
        }
        .buttonStyle(PressScaleButtonStyle())

        Spacer()
      }
    }
    .padding(.horizontal, MeetPRSpacing.space4)
    .padding(.bottom, MeetPRSpacing.point3)
    .overlay(alignment: .bottom) {
      Rectangle()
        .fill(Color.MeetPR.borderDefault)
        .frame(height: 1)
    }
  }

  private var videoBadge: VideoBadgeInfo {
    draft.videoBadge(
      weight: SetEntryValue.enteredWeight(from: weightText),
      reps: SetEntryValue.enteredReps(from: repsText), rpe: enteredVideoRPE, setNumber: setNumber)
  }

  private var enteredVideoRPE: Decimal? {
    guard effortMode == .rpe, !showsRPEPlaceholder else { return nil }
    return SetEntryValue.enteredRPE(from: rpeText)
  }

  // MARK: - Plate guidance

  private var plateSection: some View {
    VStack(spacing: MeetPRSpacing.zero) {
      // On a 852pt-tall phone the spec's 148pt barbell pushed the video row
      // under the footer, so the camera button only existed if you scrolled
      // (David 2026-07-29, iPhone 17e). The barbell is the one decorative
      // block here, so it gives up the ~40pt the controls need.
      PlateVisual(totalKg: totalWeight, hasCollar: collarOn, height: 108)

      HStack(spacing: MeetPRSpacing.point10) {
        Text(breakdownLine)
          .font(.MeetPR.mono(size: MeetPRFontMetrics.size13, weight: .semibold))
          .foregroundStyle(Color.MeetPR.textPrimary)
          .lineSpacing(MeetPRSpacing.point2)
          .frame(maxWidth: .infinity, alignment: .leading)

        collarToggle
      }
      .padding(.top, MeetPRSpacing.point6)
    }
  }

  private var collarToggle: some View {
    Button {
      collarOn.toggle()
    } label: {
      HStack(spacing: MeetPRSpacing.space2) {
        if collarOn {
          Image(systemName: "checkmark.circle.fill")
            .font(.system(size: MeetPRFontMetrics.size17, weight: .semibold))
            .foregroundStyle(Color.MeetPR.gold500)
        } else {
          Circle()
            .stroke(Color.MeetPR.textMuted, lineWidth: 2)
            .frame(width: 17, height: 17)
        }

        Text(StudentStrings.localized(.setEntrySheet007))
          .font(.MeetPR.body(size: MeetPRFontMetrics.size14, weight: .medium))
          .foregroundStyle(collarOn ? Color.MeetPR.textPrimary : Color.MeetPR.textMuted)
      }
      .padding(.horizontal, MeetPRSpacing.point14)
      .padding(.vertical, MeetPRSpacing.space2)
      .background(Color.MeetPR.surfaceCard)
      .clipShape(.rect(cornerRadius: MeetPRRadius.pill))
      .overlay {
        Capsule()
          .stroke(
            collarOn
              ? Color.MeetPR.goldRGB.opacity(0.45)
              : Color.MeetPR.borderDefault,
            lineWidth: 1
          )
      }
      .frame(minHeight: MeetPRSpacing.minimumHitTarget)
    }
    .buttonStyle(PressScaleButtonStyle())
    .accessibilityIdentifier("setEntry.collarToggle")
  }

  // MARK: - Number steppers

  // swiftlint:disable:next function_body_length
  private func numberStepper(
    label: String,
    annotation: String,
    value: String,
    unit: String,
    isAutomatic: Bool = false,
    onDecrement: @escaping @MainActor () -> Void,
    onIncrement: @escaping @MainActor () -> Void,
    onOpenPad: @escaping @MainActor () -> Void
  ) -> some View {
    VStack(spacing: MeetPRSpacing.space1) {
      HStack {
        Text(label)
          .font(.MeetPR.mono(size: MeetPRFontMetrics.size12, weight: .medium))
          .tracking(0.96)
          .foregroundStyle(Color.MeetPR.textMuted)
        Spacer()
        Text(annotation)
          .font(.MeetPR.mono(size: MeetPRFontMetrics.size10))
          .foregroundStyle(Color.MeetPR.textMuted)
      }

      HStack(spacing: MeetPRSpacing.space3) {
        stepButton(systemImage: "minus", action: onDecrement)

        Button(action: onOpenPad) {
          HStack(alignment: .lastTextBaseline, spacing: MeetPRSpacing.point6) {
            Text(value.isEmpty ? "—" : value)
              .font(.MeetPR.mono(size: MeetPRFontMetrics.size30, weight: .bold))
              .foregroundStyle(
                isAutomatic
                  ? Color.MeetPR.textSecondary
                  : Color.MeetPR.textPrimary
              )
              .monospacedDigit()
              .contentTransition(.numericText())
            Text(unit)
              .font(.MeetPR.body(size: MeetPRFontMetrics.size14, weight: .bold))
              .foregroundStyle(Color.MeetPR.textMuted)
          }
          .frame(maxWidth: .infinity)
          .frame(height: MeetPRSpacing.point48)
          .background(Color.MeetPR.surfaceCard)
          .clipShape(.rect(cornerRadius: MeetPRRadius.card))
          .overlay {
            if isAutomatic {
              RoundedRectangle(cornerRadius: MeetPRRadius.card)
                .stroke(
                  Color.MeetPR.goldRGB.opacity(0.45),
                  style: StrokeStyle(lineWidth: 1.5, dash: [2, 3])
                )
            }
          }
          .overlay(alignment: .topTrailing) {
            if isAutomatic {
              Text(StudentStrings.localized(.todayWorkoutTypes027))
                .font(.MeetPR.mono(size: MeetPRFontMetrics.size9))
                .tracking(0.72)
                .foregroundStyle(Color.MeetPR.goldText)
                .padding(.horizontal, MeetPRSpacing.point5)
                .background(Color.MeetPR.bgBase)
                .offset(x: -MeetPRSpacing.point10, y: -MeetPRSpacing.point6)
                .accessibilityIdentifier("setEntry.autoCalculatedBadge")
            }
          }
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityLabel("\(label) \(value) \(unit)")

        stepButton(systemImage: "plus", action: onIncrement)
      }
    }
  }

  private func stepButton(
    systemImage: String,
    action: @escaping @MainActor () -> Void
  ) -> some View {
    Button(action: action) {
      Image(systemName: systemImage)
        .font(.system(size: MeetPRFontMetrics.size20, weight: .semibold))
        .foregroundStyle(Color.MeetPR.gold500)
        .frame(width: MeetPRSpacing.point48, height: MeetPRSpacing.point48)
        .background(Color.MeetPR.goldRGB.opacity(0.12))
        .clipShape(.circle)
        .overlay {
          Circle()
            .stroke(Color.MeetPR.goldRGB.opacity(0.3), lineWidth: 1)
        }
    }
    .buttonStyle(PressScaleButtonStyle())
  }

  // MARK: - RPE

  private var rpeSection: some View {
    VStack(spacing: MeetPRSpacing.space2) {
      HStack(spacing: 0) {
        Group {
          if draft.isAccessory && draft.loggedSetID == nil {
            Button {
              effortMode = effortMode == .rpe ? .rir : .rpe
              rpeText = ""
              showsRPEPlaceholder = true
            } label: {
              EffortToggleLabel(text: effortMode.label)
            }
            .frame(
              minWidth: MeetPRSpacing.minimumHitTarget,
              minHeight: MeetPRSpacing.minimumHitTarget
            )
            .accessibilityLabel(StudentStrings.localized(.accessoryEffortSwitch))
          } else {
            Text(effortMode.label)
          }
        }
        .font(.MeetPR.mono(size: MeetPRFontMetrics.size12, weight: .medium))
        .tracking(0.96)
        .foregroundStyle(Color.MeetPR.textMuted)
        EffortExplainerButton(kind: effortMode)
        Spacer()
        Text(effortMode == .rir ? "0–9 · 1" : "5–10 · 0.5")
          .font(.MeetPR.mono(size: MeetPRFontMetrics.size10))
          .foregroundStyle(Color.MeetPR.textMuted)
      }

      if effortMode == .rir {
        TextField("0–9", text: $rpeText)
          .textFieldStyle(.roundedBorder)
          .font(.body.monospacedDigit())
          .accessibilityLabel("RIR")
          #if os(iOS)
            .keyboardType(.numberPad)
          #endif
        EffortRIRHint(value: rpeText)
      } else {
        SetEntryRPEScale(
          value: rpeBinding,
          placeholder: showsRPEPlaceholder || rpeText.isEmpty
            ? StudentStrings.localized(.todayWorkoutTypes028)
            : nil
        )
      }
    }
  }

  private var rpeBinding: Binding<Double> {
    Binding(
      get: { NSDecimalNumber(decimal: rpeValue).doubleValue },
      set: {
        rpeText = SetEntryValue.rpeText($0)
        showsRPEPlaceholder = false
      }
    )
  }

  // MARK: - NumberPad

  private func openNumberPad(_ field: MeetPRNumberPad.Field) {
    switch field {
    case .weight: focusedField = .weight
    case .reps: focusedField = .reps
    case .rpe, .rir: return
    }
    activeNumberPad = field
    numberPadEdit = SetEntryNumberPadEdit(
      field: field, original: field == .weight ? weightText : repsText,
      minimumWeight: draft.isAccessory ? 0 : 20, allowsEmptyReps: draft.prescribed.isFailure)
  }

  private func closeNumberPad() {
    focusedField = nil
    activeNumberPad = nil
    numberPadEdit = nil
  }

  private func previewNumberPad(_ text: String) {
    numberPadEdit?.update(text)
    if activeNumberPad == .weight {
      weightText = text
    } else {
      repsText = numberPadEdit?.displayText ?? text
    }
  }

  private func finishNumberPad() {
    guard let edit = numberPadEdit else { return }
    guard let value = edit.valueToSave else {
      if edit.field == .weight { weightText = edit.original } else { repsText = edit.original }
      closeNumberPad()
      return
    }
    if edit.field == .weight {
      updateWeight(Decimal(value))
    } else {
      repsText = draft.prescribed.isFailure ? edit.displayText : Int(value).formatted()
    }
    closeNumberPad()
  }

  private func numberPadOverlay(field: MeetPRNumberPad.Field) -> some View {
    ZStack(alignment: .bottom) {
      Button(action: finishNumberPad) {
        Color.black.opacity(0.55)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      .ignoresSafeArea()
      .accessibilityHidden(true)

      MeetPRNumberPad(
        field: field,
        value: field == .weight ? totalWeight : Double(repsValue),
        minimumWeight: draft.isAccessory ? 0 : 20,
        emptyRepsLabel: draft.prescribed.isFailure
          ? StudentStrings.localized(.loadTypeFailure) : nil,
        onCommit: { _ in finishNumberPad() },
        onCancel: finishNumberPad,
        onTextChange: previewNumberPad, dismissTitle: DesignSystemStrings.done
      )
    }
  }

  // MARK: - Footer

  private var footer: some View {
    VStack(spacing: MeetPRSpacing.space3) {
      SetEntryCompleteButton {
        save(failed: false)
      }
      .disabled(
        !draft.prescribed.hasUnspecifiedLoad
          && !SetEntryValue.allowsCompletion(weightText: weightText)
      )
      .opacity(
        draft.prescribed.hasUnspecifiedLoad
          || SetEntryValue.allowsCompletion(weightText: weightText) ? 1 : 0.45)
      if attemptedCompletion, draft.prescribed.loadMode == .freeWeight,
        enteredLoadTypeWeight == nil
      {
        Text(StudentStrings.replacing(.loadTypeMissingWeight, values: [String(setNumber)]))
          .font(.caption).foregroundStyle(Color.MeetPR.danger)
      }

      Button {
        save(failed: true)
      } label: {
        HStack(spacing: MeetPRSpacing.point6) {
          Image(systemName: "xmark")
            .font(.system(size: MeetPRFontMetrics.size14, weight: .semibold))
          Text(StudentStrings.localized(.setEntrySheet009))
            .font(.MeetPR.body(size: MeetPRFontMetrics.size13))
        }
        .foregroundStyle(Color.MeetPR.textMuted)
        .frame(maxWidth: .infinity)
        .frame(minHeight: MeetPRSpacing.minimumHitTarget)
      }
      .buttonStyle(PressScaleButtonStyle())
    }
    .padding(.horizontal, MeetPRSpacing.space4)
    .padding(.top, MeetPRSpacing.point10)
    .padding(.bottom, MeetPRSpacing.space5)
    .background(Color.MeetPR.bgBase)
    .overlay(alignment: .top) {
      Rectangle()
        .fill(Color.MeetPR.borderDefault)
        .frame(height: 1)
    }
  }

  private func updateWeight(_ weight: Decimal) {
    weightText = SetEntryValue.text(weight)
    isAutomaticWeight = false
  }
}

enum SetEntryNumberField: Sendable {
  case weight
  case reps
  case rpe
}

// MARK: - Draft persistence

extension SetEntrySheet {
  fileprivate var liveDraft: TodayWorkoutViewModel.SetRowDraft {
    viewModel.currentDrafts?.first(where: { $0.id == draft.id }) ?? draft
  }

  fileprivate func syncDraftEdits() {
    guard let rowIndex = viewModel.videoRowIndex(draftID: draft.id, trainingDate: trainingDate)
    else {
      return
    }
    viewModel.updateWeight(
      rowIndex: rowIndex,
      weight: draft.prescribed.hasUnspecifiedLoad ? enteredLoadTypeWeight : weightValue)
    viewModel.updateReps(rowIndex: rowIndex, reps: draft.prescribed.keptReps(repsValue))
    viewModel.updateEffort(
      rowIndex: rowIndex,
      rpe: effortMode == .rir
        ? nil
        : draft.isAccessory || draft.isExtra || draft.prescribed.hasUnspecifiedLoad
          || draft.prescribed.weightRange != nil
          ? SetEntryValue.enteredRPE(from: rpeText) : rpeValue,
      rir: effortMode == .rir ? Int(rpeText) : nil, isPlaceholder: showsRPEPlaceholder)

  }

  fileprivate func save(failed: Bool) {
    attemptedCompletion = true
    if effortMode == .rir && !rpeText.isEmpty {
      guard let value = Int(rpeText), (0...9).contains(value) else { return }
    }
    guard !draft.prescribed.hasUnspecifiedLoad || enteredLoadTypeWeight != nil else { return }
    closeNumberPad()
    syncDraftEdits()
    Task {
      if await viewModel.commitSet(rowIndex: rowIndex, failed: failed) {
        dismiss()
      }
    }
  }
}

private struct SetEntryErrorAlert: ViewModifier {
  let viewModel: TodayWorkoutViewModel

  private var isPresented: Binding<Bool> {
    Binding(
      get: { viewModel.actionErrorMessage != nil },
      set: { if !$0 { viewModel.clearActionError() } }
    )
  }

  func body(content: Content) -> some View {
    content.alert(StudentStrings.localized(.setEntrySheet010), isPresented: isPresented) {
      Button(StudentStrings.localized(.setEntrySheet011), role: .cancel) {
        viewModel.clearActionError()
      }
    } message: {
      Text(viewModel.actionErrorMessage ?? "")
    }
  }
}

@available(iOS 17.0, macOS 14.0, *)
private struct SetEntryCompleteButton: View {
  @Environment(\.colorScheme) private var colorScheme
  let action: @MainActor () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: MeetPRSpacing.space2) {
        Image(systemName: "checkmark")
          .font(.system(size: MeetPRFontMetrics.size20, weight: .bold))
        Text(StudentStrings.localized(.setEntrySheet012))
          .font(.MeetPR.display(size: MeetPRFontMetrics.size16))
      }
      .foregroundStyle(Color.MeetPR.ctaText)
      .frame(maxWidth: .infinity)
      .frame(height: MeetPRSpacing.point52)
      .background(Color.MeetPR.ctaBackground)
      .clipShape(.rect(cornerRadius: MeetPRRadius.pill))
      .overlay(alignment: .top) {
        if colorScheme == .dark {
          Capsule()
            .stroke(Color.MeetPR.ctaTopHighlight.opacity(0.55), lineWidth: 1.5)
            .mask(alignment: .top) {
              Rectangle().frame(height: MeetPRSpacing.point2)
            }
        }
      }
      .overlay(alignment: .bottom) {
        if colorScheme == .dark {
          Capsule()
            .stroke(Color.MeetPR.ctaBottomShade.opacity(0.25), lineWidth: 2)
            .mask(alignment: .bottom) {
              Rectangle().frame(height: MeetPRSpacing.point3)
            }
        }
      }
      .shadow(
        color: outerShadow?.color ?? .clear,
        radius: outerShadow?.swiftUIRadius ?? 0,
        x: outerShadow?.offsetX ?? 0,
        y: outerShadow?.offsetY ?? 0
      )
    }
    .buttonStyle(PressScaleButtonStyle())
  }

  private var outerShadow: MeetPRShadowToken? {
    MeetPRVisualEffects.ctaMold(for: colorScheme)
      .last(where: { !$0.isInset && $0.blur > 0 })
  }
}

// swiftlint:enable file_length function_parameter_count type_body_length

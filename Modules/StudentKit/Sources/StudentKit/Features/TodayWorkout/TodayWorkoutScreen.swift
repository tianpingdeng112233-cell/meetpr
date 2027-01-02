// swiftlint:disable file_length
import CoreModels
import DesignSystem
import SwiftUI

enum TodayWorkoutDayState: Equatable {
  case completed(canUndo: Bool, editable: Bool = false)
  case current
  case upcoming(previousDay: StudentPlanDay?)

  var isEditable: Bool {
    if case .completed(_, let editable) = self { return editable }
    if case .current = self { return true }
    return false
  }
}

@available(iOS 17.0, macOS 14.0, *)
struct TodayWorkoutScreen<SequenceContent: View>: View {
  enum Content {
    case loading
    case workout(TodayWorkoutPresentation)
    case noPlan
    case error(String)
  }

  let content: Content
  let weekCode: String
  let dayState: TodayWorkoutDayState
  let reviewCompleted: Bool
  let unreadCount: Int
  let showsNotifications: Bool
  let coachName: String
  let showsAskCoach: Bool
  let isPreparingAskCoach: Bool
  @Binding var collapsedExercises: [UUID: Bool]
  let sequenceContent: SequenceContent
  let onBackToToday: () -> Void
  let onRefresh: () -> Void
  let onHistory: () -> Void
  let onReadiness: () -> Void
  let onNotifications: () -> Void
  let onMessageCoach: () -> Void
  let onAskCoach: () -> Void
  let onStart: () -> Void
  let onQuickLog: () -> Void
  let onEdit: (TodayWorkoutPresentation.Row) -> Void
  let onVideoAction: (TodayWorkoutPresentation.Row) -> Void
  let onComplete: () -> Void
  var accessoryViewModel: TodayWorkoutViewModel?
  var accessoryPreviousLogs: [UUID: [Int: StudentSetLog]] = [:]
  var sequencePage: TrainingSequencePage?
  var gymDayToday: Date = WorkoutDatePolicy.gymDayToday()
  var completionDockTop: CGFloat?
  var videoFailureCount = 0
  var onRetryVideos: () -> Void = {}
  var videoCompletion: VideoCompletionPresentation?
  var onExerciseNote: (TodayWorkoutSetRowDraft) -> Void = { _ in }
  var onRefreshAsync: (() async -> Void)?
  var weightEntry: BodyWeightEntryModel?
  var studentID: UUID?
  var showsTargetEditor: Binding<Bool> = .constant(false)
  var emptyState: TrainingEmptyStatePresentation?
  var showsCoach = true
  var onEditProfile: () -> Void = {}
  var handoffSummary: StudentPlanHandoff.Entry?
  var browsingUpcoming = false
  var showsReturnToCurrent = false
  /// The floating rest ring would cover the end of the full-width add button.
  var restRingVisible = false
  var onCycleOutlook: (() -> Void)?

  @State private var scrollTarget: UUID?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isManualScrolling = false
  @State private var viewport = CGRect.zero
  private var scrollBottom: CGFloat { viewport.maxY }
  @Environment(WorkoutKeypadSession.self) private var keypad: WorkoutKeypadSession?
  @State private var feedbackExercises: [UUID] = []

  var body: some View {
    trainingScrollView
      .modifier(WorkoutKeypadScrollAvoidance())
      .sensoryFeedback(
        .impact(weight: .light), trigger: accessoryViewModel?.inlineCompletionFeedback ?? 0
      )
      .sensoryFeedback(.warning, trigger: accessoryViewModel?.inlineWarningFeedback ?? 0)
  }

  private var trainingScrollView: some View {
    ScrollView {
      trainingScrollContent
    }
    .scrollIndicators(.hidden)
    .scrollPosition(id: $scrollTarget, anchor: .top)
    .modifier(
      TrainingScrollInteraction(isScrolling: $isManualScrolling)
    )
    .onChange(of: isManualScrolling) { _, scrolling in
      if scrolling { accessoryViewModel?.swipeHint.cancel() }
    }
    .onDisappear { accessoryViewModel?.swipeHint.cancel() }
    .refreshable {
      if let onRefreshAsync { await onRefreshAsync() } else { onRefresh() }
    }
    .background(Color.MeetPR.bgBase)
    .onGeometryChange(for: CGRect.self) {
      $0.frame(in: .global)
    } action: {
      viewport = $0
    }
    // The keypad lives outside the list. Close it with its exercise, or it keeps editing hidden rows.
    // While a title is waiting to be measured, the handler below closes it: dismissing clears that request.
    .onChange(of: accessoryViewModel?.expandedAllDayExerciseID) {
      if accessoryViewModel?.exerciseScrollTarget == nil { keypad?.dismiss() }
    }
    .onPreferenceChange(ExerciseTitleKey.self) { title in
      guard let title, let model = accessoryViewModel, model.exerciseScrollTarget == title.id
      else { return }
      let added = model.addedScrollTarget == title.id
      model.didCheckExerciseTitle(title.id)
      let panelTop = keypad?.panelTop ?? 0
      keypad?.dismiss()
      guard
        added
          || title.needsScroll(
            in: viewport, dockTop: completionDockTop, panelTop: panelTop > 0 ? panelTop : nil)
      else { return }
      withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
        scrollTarget = title.id
      }
    }
  }

  private var trainingScrollContent: some View {
    TrainingContentStack(recording: flowSnapshot.dayID != nil) {
      TodayWorkoutHeader(
        weekCode: emptyState?.heading ?? String(weekCode.prefix { $0 != "D" }),
        unreadCount: unreadCount,
        showsNotifications: showsNotifications,
        onRefresh: onRefresh,
        onReadiness: onReadiness,
        onNotifications: onNotifications,
        onBackToToday: onBackToToday,
        browsingUpcoming: browsingUpcoming, showsReturnToCurrent: showsReturnToCurrent,
        onCycleOutlook: onCycleOutlook
      )

      MeetEntryCard(reminder: true)
      if let handoffSummary {
        PlanHandoffSubtitle(summary: handoffSummary)
      }
      if let weightEntry, let studentID {
        MeetWeightStrip(
          studentID: studentID, model: weightEntry, showsTargetEditor: showsTargetEditor)
      }
      if let emptyState {
        if accessoryViewModel?.adjacentPlan(forward: false) != nil
          || accessoryViewModel?.planDays.contains(where: { $0.skip?.status == .approved }) == true
        {
          sequenceContent
        }
        TrainingEmptyStateView(
          presentation: emptyState, coachName: coachName, showsCoach: showsCoach,
          onCoach: onMessageCoach, onProfile: onEditProfile, showsTargetEditor: showsTargetEditor)
      } else {
        sequenceContent
          .background {
            GeometryReader { proxy in
              Color.clear.preference(
                key: RestRingHeaderBottomKey.self, value: proxy.frame(in: .global).maxY)
            }
          }
        screenContent
      }
    }
    .padding(.horizontal, MeetPRSpacing.pageHorizontal)
    .padding(.top, MeetPRSpacing.point6)
    .padding(.bottom, contentBottom + completionBottomInset(scrollBottom: scrollBottom))
    .background {
      if keypad?.allowsBackgroundInteraction == true {
        Button {
          keypad?.dismiss()
        } label: {
          Color.clear.contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHidden(true)
      }
    }
  }

  private var contentBottom: CGFloat {
    restRingVisible
      ? RestRingMetrics.diameter + MeetPRSpacing.space3 + MeetPRSpacing.space2
      : MeetPRSpacing.point28
  }

  // Reserve only the dock's actual overlap if NavigationStack does not forward
  // its inset. When safeAreaInset already shrinks the scroll view, this is zero.
  func completionBottomInset(scrollBottom: CGFloat) -> CGFloat {
    guard let completionDockTop else { return 0 }
    return max(0, scrollBottom - completionDockTop)
  }

  @ViewBuilder
  private var screenContent: some View {
    switch content {
    case .loading:
      ProgressView()
        .frame(maxWidth: .infinity, minHeight: 220)
    case .workout(let presentation):
      if videoFailureCount > 0 {
        VideoFailureBanner(
          count: videoFailureCount, historical: !dayState.isEditable, retry: onRetryVideos)
      }
      AllDaySheetView(
        presentation: presentation, viewModel: accessoryViewModel,
        editable: dayState.isEditable, today: gymDayToday,
        onVideo: onVideoAction, onNote: onExerciseNote)
      completionContent(presentation)
    case .noPlan:
      TodayWorkoutPlanUnavailableCard(
        coachName: coachName,
        onMessageCoach: onMessageCoach
      )
    case .error(let message):
      ContentUnavailableView(
        StudentStrings.localized(.todayWorkoutScreen001),
        systemImage: "exclamationmark.triangle",
        description: Text(message)
      )
      .frame(maxWidth: .infinity, minHeight: 220)
    }
  }

  @ViewBuilder
  private func completionContent(_ presentation: TodayWorkoutPresentation) -> some View {
    if presentation.completionAvailability(isEditable: dayState.isEditable).button,
      !presentation.completionAvailability(isEditable: dayState.isEditable).sticky,
      videoCompletion?.waiting != true
    {
      // Ask-coach moved to the hero card's top-right corner once the action
      // row is gone (David 2026-08-08) — nothing sits above the finish button.
      let progress = presentation.trainingFlow(isEditable: true)?.progress ?? presentation.progress
      if !progress.allDone, accessoryViewModel?.setSyncCompletion?.phase ?? .idle == .idle {
        TodayWorkoutRemainingPill(text: progress.remainingText)
      }
      VideoCompletionControl(
        presentation: videoCompletion,
        coordinator: accessoryViewModel?.setSyncCompletion,
        progress: presentation.setProgress,
        onComplete: onComplete,
        onRetry: onRetryVideos)
    }
  }
}

/// Preserves the standard-size header and gives accessibility text the full
/// card width, with the same single ask-coach button below it.
struct TodayWorkoutRecordingHeader: View {
  let exerciseName: String
  let showsAskCoach: Bool
  let isPreparingAskCoach: Bool
  let onAskCoach: () -> Void
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    let layout =
      dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: MeetPRSpacing.space2))
      : AnyLayout(HStackLayout(alignment: .top, spacing: MeetPRSpacing.space2))
    layout {
      Text(exerciseName)
        .font(.MeetPR.display(size: MeetPRFontMetrics.size22))
        .foregroundStyle(Color.MeetPR.textPrimary)
        .fixedSize(horizontal: false, vertical: true)
      if !dynamicTypeSize.isAccessibilitySize {
        Spacer(minLength: MeetPRSpacing.space2)
      }
      if showsAskCoach {
        TodayWorkoutAskCoachCornerButton(
          isPreparing: isPreparingAskCoach, action: onAskCoach
        )
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

// Hero-card corner variant: a compact「问教练」text chip instead of the
// action row's square icon (David 2026-08-08 真机走查).
private struct TodayWorkoutAskCoachCornerButton: View {
  let isPreparing: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Group {
        if isPreparing {
          ProgressView()
            .controlSize(.small)
            .tint(Color.MeetPR.textTertiary)
        } else {
          Text(StudentStrings.askCoach)
            .font(.MeetPR.body(size: MeetPRFontMetrics.size13, weight: .bold))
            .foregroundStyle(Color.MeetPR.textPrimary)
        }
      }
      .padding(.horizontal, MeetPRSpacing.point13)
      .frame(minHeight: 36)
      .background(Color.MeetPR.surfaceCard)
      .overlay {
        Capsule().stroke(Color.MeetPR.borderStrong, lineWidth: 1)
      }
      .clipShape(.capsule)
      // 36pt visual capsule, 44pt hit target (MeetPRSpacing.minimumHitTarget).
      .frame(minHeight: MeetPRSpacing.minimumHitTarget)
      .contentShape(.rect)
    }
    .disabled(isPreparing)
    .accessibilityIdentifier("todayWorkout.askCoach")
  }
}

/// Design source:
/// `docs/design/handoff-v3/empty-states/MeetPR 学员端 空状态 暗色.html`
/// scene 07, training-content dashed slot.
@available(iOS 17.0, macOS 14.0, *)
private struct TodayWorkoutPlanUnavailableCard: View {
  let coachName: String
  let onMessageCoach: () -> Void

  var body: some View {
    VStack(spacing: MeetPRSpacing.space3) {
      TodayWorkoutPlanSkeleton()

      Text(StudentStrings.localized(.todayWorkoutScreen002))
        .font(.MeetPR.body(size: MeetPRFontMetrics.size16, weight: .bold))
        .foregroundStyle(Color.MeetPR.textPrimary)
      Text(StudentStrings.replacing(.todayWorkoutScreen003, values: ["\(coachName)"]))
        .font(.MeetPR.body(size: MeetPRFontMetrics.size13))
        .foregroundStyle(Color.MeetPR.textMuted)
        .multilineTextAlignment(.center)
        .lineSpacing(4)
        .frame(maxWidth: 260)
      Button(StudentStrings.localized(.todayWorkoutScreen004), action: onMessageCoach)
        .font(.MeetPR.body(size: MeetPRFontMetrics.size13, weight: .bold))
        .foregroundStyle(Color.MeetPR.textPrimary)
        .padding(.horizontal, MeetPRSpacing.point18)
        .frame(minHeight: 38)
        .overlay {
          Capsule().stroke(Color.MeetPR.borderStrong, lineWidth: 1)
        }
    }
    .padding(.horizontal, MeetPRSpacing.point18)
    .padding(.vertical, MeetPRSpacing.point26)
    .frame(maxWidth: .infinity)
    .background(Color.MeetPR.bgInset)
    .clipShape(.rect(cornerRadius: 16))
    .accessibilityElement(children: .combine)
  }
}

@available(iOS 17.0, macOS 14.0, *)
private struct TodayWorkoutPlanSkeleton: View {
  var body: some View {
    ZStack(alignment: .bottomTrailing) {
      Canvas { context, _ in
        drawSkeletonRow(
          in: &context,
          frame: CGRect(x: 4, y: 4, width: 64, height: 12),
          opacity: 1,
          labelWidth: 18
        )
        drawSkeletonRow(
          in: &context,
          frame: CGRect(x: 4, y: 22, width: 52, height: 12),
          opacity: 0.7,
          labelWidth: 14
        )
        drawSkeletonRow(
          in: &context,
          frame: CGRect(x: 4, y: 40, width: 40, height: 12),
          opacity: 0.4,
          labelWidth: nil
        )
      }
      .frame(width: 72, height: 56)

      Circle()
        .fill(Color.MeetPR.gold500)
        .frame(width: 22, height: 22)
        .overlay {
          Image(systemName: "clock")
            .font(.MeetPR.system(size: MeetPRFontMetrics.size10, weight: .bold))
            .foregroundStyle(Color.MeetPR.inkOnGold)
        }
        .overlay {
          Circle().stroke(Color.MeetPR.bgInset, lineWidth: 2.5)
        }
        .offset(x: 7, y: 3)
    }
    .accessibilityHidden(true)
  }

  private func drawSkeletonRow(
    in context: inout GraphicsContext,
    frame: CGRect,
    opacity: Double,
    labelWidth: CGFloat?
  ) {
    context.stroke(
      Path(roundedRect: frame, cornerRadius: 4),
      with: .color(Color.MeetPR.borderStrong.opacity(opacity)),
      style: StrokeStyle(lineWidth: 1.5, dash: [4, 4])
    )
    if let labelWidth {
      context.fill(
        Path(
          roundedRect: CGRect(
            x: frame.minX + 5,
            y: frame.minY + 4,
            width: labelWidth,
            height: 4
          ),
          cornerRadius: 2
        ),
        with: .color(Color.MeetPR.borderStrong.opacity(opacity))
      )
    }
  }
}

@available(iOS 17.0, macOS 14.0, *)
private struct TodayWorkoutHeader: View {
  @Environment(\.dynamicTypeSize) private var typeSize
  let weekCode: String
  let unreadCount: Int
  let showsNotifications: Bool
  let onRefresh: () -> Void
  let onReadiness: () -> Void
  let onNotifications: () -> Void
  let onBackToToday: () -> Void

  var browsingUpcoming = false
  var showsReturnToCurrent = false
  var onCycleOutlook: (() -> Void)?

  var body: some View {
    let stacked = showsReturnToCurrent && typeSize.isAccessibilitySize
    let layout =
      stacked
      ? AnyLayout(VStackLayout(alignment: .trailing, spacing: MeetPRSpacing.space1))
      : AnyLayout(HStackLayout())
    layout {
      HStack {
        Text(weekCode)
          .font(.MeetPR.display(size: MeetPRFontMetrics.size30, weight: .extraBold))
          .foregroundStyle(Color.MeetPR.textPrimary)
        if !showsReturnToCurrent, let onCycleOutlook {
          Button(action: onCycleOutlook) {
            HStack(spacing: MeetPRSpacing.space1) {
              Text(StudentStrings.localized(.cycleTitle))
              Image(systemName: "chevron.right")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.MeetPR.goldText)
            .padding(.horizontal, MeetPRSpacing.space2)
            .padding(.vertical, MeetPRSpacing.space1)
            .background(Color.MeetPR.goldRGB.opacity(0.14), in: .capsule)
            .contentShape(.rect.inset(by: -MeetPRSpacing.space3))
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("cycle-outlook")
        }
        if browsingUpcoming {
          Text(StudentStrings.localized(.handoffNewCycle))
            .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
            .foregroundStyle(Color.MeetPR.textSecondary)
            .padding(.horizontal, MeetPRSpacing.space2)
            .padding(.vertical, MeetPRSpacing.space1)
            .background(Color.MeetPR.bgStack, in: .capsule)
        }
        Spacer()
      }
      if showsReturnToCurrent {
        Button(StudentStrings.localized(.handoffReturn), action: onBackToToday)
          .font(.caption.weight(.semibold))
          .foregroundStyle(Color.MeetPR.textPrimary)
          .padding(.horizontal, MeetPRSpacing.space3)
          .padding(.vertical, MeetPRSpacing.space1)
          .overlay { Capsule().stroke(Color.MeetPR.textMuted) }
          .buttonStyle(PressScaleButtonStyle())
          .frame(minHeight: MeetPRSpacing.minimumHitTarget)
      }
    }
  }
}

@available(iOS 17.0, macOS 14.0, *)
private struct TrainingHeaderButton<Icon: View>: View {
  let accessibilityLabel: String
  let action: () -> Void
  let icon: Icon

  init(
    accessibilityLabel: String,
    action: @escaping () -> Void,
    @ViewBuilder icon: () -> Icon
  ) {
    self.accessibilityLabel = accessibilityLabel
    self.action = action
    self.icon = icon()
  }

  var body: some View {
    Button(action: action) {
      icon
        .frame(width: 18, height: 18)
        .frame(width: MeetPRSpacing.point40, height: MeetPRSpacing.point40)
        .background(Color.MeetPR.surfaceCard, in: .circle)
        .frame(
          width: MeetPRSpacing.minimumHitTarget,
          height: MeetPRSpacing.minimumHitTarget
        )
        .contentShape(.rect)
    }
    .buttonStyle(PressScaleButtonStyle())
    .accessibilityLabel(accessibilityLabel)
  }
}

// swiftlint:disable:next type_body_length
struct TodayWorkoutHero: View {
  let presentation: TodayWorkoutPresentation
  let isEditable: Bool
  let onStart: () -> Void
  let onQuickLog: () -> Void
  let onEdit: (TodayWorkoutPresentation.Row) -> Void
  let onVideoAction: (TodayWorkoutPresentation.Row) -> Void
  let showsAskCoach: Bool
  let isPreparingAskCoach: Bool
  let onAskCoach: () -> Void

  var accessoryViewModel: TodayWorkoutViewModel?
  var accessoryPreviousLogs: [UUID: [Int: StudentSetLog]] = [:]

  private var heroProgress: TodayWorkoutProgress {
    presentation.trainingFlow(isEditable: isEditable)?.progress ?? presentation.progress
  }

  var body: some View {
    ZStack(alignment: .leading) {
      Color.MeetPR.bgInset

      LinearGradient(
        colors: [
          Color.MeetPR.gold300,
          Color.MeetPR.gold400,
          Color.MeetPR.gold500,
        ],
        startPoint: .top,
        endPoint: .bottom
      )
      .frame(width: MeetPRSpacing.point3)
      .frame(maxHeight: .infinity)

      Group {
        switch presentation.heroMode {
        case .list:
          listHero
        case .recording:
          recordingHero
        }
      }
      .padding(MeetPRSpacing.space4)
      .padding(.leading, MeetPRSpacing.point3)
    }
    .clipShape(
      .rect(
        topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: 16, topTrailingRadius: 16
      )
    )
    .overlay {
      UnevenRoundedRectangle(
        topLeadingRadius: 0,
        bottomLeadingRadius: 0,
        bottomTrailingRadius: MeetPRRadius.card,
        topTrailingRadius: MeetPRRadius.card
      )
      .stroke(Color.MeetPR.borderStrong, lineWidth: 1)
    }
  }

  private var listHero: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.zero) {
      TodayWorkoutActionSummary(
        presentation: presentation, showsAskCoach: showsAskCoach,
        isPreparingAskCoach: isPreparingAskCoach, onAskCoach: onAskCoach
      )
      .padding(.bottom, MeetPRSpacing.point14)

      if isEditable {
        GoldCTA(
          StudentStrings.localized(.evaluationPeriodView012),
          sub: nil,
          icon: .none,
          action: onStart
        )

        if presentation.allowsQuickLog(isEditable: isEditable) {
          TodayWorkoutQuickLogEntry(action: onQuickLog)
        }
      }
    }
  }

  @ViewBuilder
  private var recordingHero: some View {
    if let exercise = presentation.accessoryExercise(isEditable: isEditable),
      let accessoryViewModel
    {
      AccessoryWorkoutHero(
        exercise: exercise, exerciseTotal: presentation.exercises.count,
        accessoryViewModel: accessoryViewModel,
        previousLogs: accessoryPreviousLogs[exercise.id] ?? [:],
        showsAskCoach: showsAskCoach, isPreparingAskCoach: isPreparingAskCoach,
        onAskCoach: onAskCoach, onEdit: onEdit)
    } else if let row = presentation.trainingFlow(isEditable: isEditable)?.currentRow
      ?? presentation.currentRow,
      let exercise = presentation.exercises.first(where: { $0.id == row.draft.planExerciseID })
    {
      // The design's recording state shows the active set card and the
      // per-exercise set table only — the「今日训练」summary card belongs to
      // the pre-start list state and never coexists with the active card
      // (David 2026-08-07 真机走查).
      VStack(alignment: .leading, spacing: MeetPRSpacing.zero) {
        TodayWorkoutRecordingHeader(
          exerciseName: exercise.name,
          showsAskCoach: showsAskCoach,
          isPreparingAskCoach: isPreparingAskCoach,
          onAskCoach: onAskCoach
        )
        .padding(.bottom, MeetPRSpacing.point3)

        if presentation.trainingFlow(isEditable: isEditable) != nil,
          !row.draft.isAccessory
        {
          TrainingSetProgressBar(drafts: exercise.rows.map(\.draft))
            .padding(.vertical, MeetPRSpacing.space3)
        }

        if let note = CoachNoteDisplay.heroExerciseNote(
          isEditable: isEditable, notes: exercise.note)
        {
          HeroCoachNote(note: note)
            .padding(.vertical, MeetPRSpacing.space2)
        }

        Text(exercise.reference)
          .font(.MeetPR.mono(size: MeetPRFontMetrics.size12))
          .foregroundStyle(Color.MeetPR.textTertiary)
          .padding(.bottom, MeetPRSpacing.point11)

        HStack(spacing: MeetPRSpacing.space2) {
          Text(
            heroProgress.allDone
              ? StudentStrings.localized(.todayWorkoutScreen009)
              : StudentStrings.localized(.todayWorkoutScreen010)
          )
          .font(.MeetPR.mono(size: MeetPRFontMetrics.size11, weight: .bold))
          .tracking(0.55)
          .foregroundStyle(
            heroProgress.allDone
              ? Color.MeetPR.success
              : Color.MeetPR.goldText
          )
          .padding(.horizontal, MeetPRSpacing.point11)
          .padding(.vertical, MeetPRSpacing.point3)
          .background(
            (heroProgress.allDone
              ? Color.MeetPR.successRGB
              : Color.MeetPR.goldRGB)
              .opacity(0.16),
            in: .capsule
          )

          Text(
            heroProgress.allDone
              ? StudentStrings.localized(.todayWorkoutScreen011)
              : heroProgress.positionText
          )
          .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
          .foregroundStyle(Color.MeetPR.textMuted)
          .accessibilityIdentifier("todayWorkout.activeSet.position")
        }
        .padding(.bottom, MeetPRSpacing.point10)

        HStack(alignment: .bottom, spacing: MeetPRSpacing.point9) {
          Text(row.heroPrimaryText)
            .font(.MeetPR.display(size: MeetPRFontMetrics.size54))
            .foregroundStyle(Color.MeetPR.textPrimary)
          if row.heroShowsWeightUnit {
            Text("KG")
              .font(.MeetPR.mono(size: MeetPRFontMetrics.size16, weight: .bold))
              .foregroundStyle(Color.MeetPR.textMuted)
              .padding(.bottom, MeetPRSpacing.space2)
          }

          Spacer()

          Text("×\(row.draft.prescribed.isFailure ? row.draft.repsText : String(row.record.reps))")
            .font(.MeetPR.body(size: MeetPRFontMetrics.size20, weight: .bold))
            .foregroundStyle(Color.MeetPR.textPrimary)
            .padding(.bottom, MeetPRSpacing.space2)
          Text(StudentStrings.localized(.todayWorkoutScreen012))
            .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
            .foregroundStyle(Color.MeetPR.textMuted)
            .padding(.bottom, MeetPRSpacing.point9)
        }

        if row.usesLegacyHero {
          // Pre-072 block, unchanged for legacy prescriptions (spec 072 §1.4).
          HStack(alignment: .firstTextBaseline, spacing: MeetPRSpacing.space2) {
            Text(StudentStrings.localized(.todayWorkoutScreen013))
              .font(.MeetPR.mono(size: MeetPRFontMetrics.size11, weight: .semibold))
              .tracking(0.55)
              .foregroundStyle(Color.MeetPR.textFaint)
            Text(numberText(row.record.rpe))
              .font(.MeetPR.display(size: MeetPRFontMetrics.size20))
              .foregroundStyle(Color.MeetPR.textPrimary)
            Text("/ 10")
              .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
              .foregroundStyle(Color.MeetPR.textFaint)
          }
          .padding(.top, MeetPRSpacing.space2)
        } else if let intensityText = row.heroSecondaryIntensityText {
          HStack(alignment: .firstTextBaseline, spacing: MeetPRSpacing.space2) {
            if let label = row.heroSecondaryLabelText {
              Text(label)
                .font(.MeetPR.mono(size: MeetPRFontMetrics.size11, weight: .semibold))
                .tracking(0.55)
                .foregroundStyle(Color.MeetPR.textFaint)
            }
            Text(intensityText)
              .font(.MeetPR.display(size: MeetPRFontMetrics.size20))
              .foregroundStyle(
                row.heroShowsWeightUnit
                  ? Color.MeetPR.textPrimary
                  : Color.MeetPR.textMuted
              )
          }
          .padding(.top, MeetPRSpacing.space2)
        }

        if let lowerNote = CoachNoteDisplay.heroLowerNote(
          isEditable: isEditable, notes: exercise.note,
          coachNote: row.draft.prescribed.visibleCoachNote)
        {
          VStack(alignment: .leading, spacing: MeetPRSpacing.point3) {
            Text(StudentStrings.localized(.todayWorkoutScreen014))
              .font(.MeetPR.mono(size: MeetPRFontMetrics.size11))
              .foregroundStyle(Color.MeetPR.textFaint)
            Text(lowerNote)
              .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
              .foregroundStyle(Color.MeetPR.coachNoteText)
              .lineSpacing(MeetPRSpacing.point6)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, MeetPRSpacing.space3)
          .padding(.vertical, MeetPRSpacing.point10)
          .background(Color.MeetPR.bgInset)
          .clipShape(.rect(cornerRadius: MeetPRRadius.inset))
          .padding(.top, MeetPRSpacing.point11)
        }

        if isEditable && !heroProgress.allDone {
          HStack(spacing: MeetPRSpacing.point9) {
            GoldCTA(
              StudentStrings.localized(.todayWorkoutScreen015),
              sub: nil,
              icon: .none,
              action: { onEdit(row) }
            )

            Button {
              onVideoAction(row)
            } label: {
              CameraOutlineIcon()
                .stroke(
                  Color.MeetPR.textTertiary,
                  style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                )
                .frame(width: 22, height: 22)
                .frame(width: 52, height: 52)
                .background(Color.MeetPR.surfaceCard)
                .overlay {
                  RoundedRectangle(cornerRadius: MeetPRRadius.control)
                    .stroke(Color.MeetPR.borderStrong, lineWidth: 1)
                }
                .clipShape(.rect(cornerRadius: MeetPRRadius.control))
            }
            .accessibilityLabel(StudentStrings.localized(.todayWorkoutScreen016))
          }
          .padding(.top, MeetPRSpacing.point13)
        }
      }
    }
  }

  private func numberText(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...2)))
  }
}

// Pre-start list state only — the recording state never shows this card
// (David 2026-08-07: the active set card and the summary must not coexist).
private struct TodayWorkoutActionSummary: View {
  let presentation: TodayWorkoutPresentation
  let showsAskCoach: Bool
  let isPreparingAskCoach: Bool
  let onAskCoach: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.point13) {
      TodayWorkoutActionSummaryHeader(
        presentation: presentation, showsAskCoach: showsAskCoach,
        isPreparingAskCoach: isPreparingAskCoach, onAskCoach: onAskCoach)

      VStack(spacing: MeetPRSpacing.space2) {
        ForEach(presentation.exercises) { exercise in
          TodayWorkoutActionSummaryRow(exercise: exercise)
        }
      }
    }
  }
}

private struct TodayWorkoutActionSummaryHeader: View {
  let presentation: TodayWorkoutPresentation
  let showsAskCoach: Bool
  let isPreparingAskCoach: Bool
  let onAskCoach: () -> Void

  var body: some View {
    HStack(alignment: .firstTextBaseline) {
      VStack(alignment: .leading, spacing: MeetPRSpacing.space1) {
        Text(StudentStrings.localized(.todayWorkoutScreen017))
          .font(.MeetPR.display(size: MeetPRFontMetrics.size22))
          .foregroundStyle(Color.MeetPR.textPrimary)
        Text(
          StudentStrings.replacing(
            .todayWorkoutScreen018, values: ["\(presentation.exercises.count)"])
            + StudentStrings.replacing(
              .todayWorkoutScreen019,
              values: ["\(presentation.exercises.flatMap(\.prescribedRows).count)"])
        )
        .font(.MeetPR.mono(size: MeetPRFontMetrics.size12))
        .foregroundStyle(Color.MeetPR.textTertiary)
      }

      Spacer()
      if showsAskCoach {
        TodayWorkoutAskCoachCornerButton(
          isPreparing: isPreparingAskCoach, action: onAskCoach)
      }
    }
  }
}

struct TodayWorkoutActionSummaryRow: View {
  let exercise: TodayWorkoutPresentation.Exercise
  @State private var expanded = false

  var body: some View {
    TodayWorkoutActionSummaryRowContent(exercise: exercise, expanded: $expanded)
  }
}

struct TodayWorkoutActionSummaryRowContent: View {
  let exercise: TodayWorkoutPresentation.Exercise
  @Binding var expanded: Bool
  var isExample = false
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.zero) {
      let row = HStack(spacing: MeetPRSpacing.point11) {
        Text((exercise.stableIndex + 1).formatted())
          .font(.MeetPR.mono(size: MeetPRFontMetrics.size11, weight: .bold))
          .foregroundStyle(Color.MeetPR.goldText)
          .frame(width: MeetPRSpacing.point22, height: MeetPRSpacing.point22)
          .background(Color.MeetPR.goldRGB.opacity(0.12))
          .clipShape(.rect(cornerRadius: MeetPRSpacing.point7))

        let layout =
          dynamicTypeSize.isAccessibilitySize
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: MeetPRSpacing.space1))
          : AnyLayout(HStackLayout(spacing: MeetPRSpacing.space2))
        layout {
          Text(exercise.name)
            .font(.MeetPR.body(size: MeetPRFontMetrics.size14, weight: .bold))
            .foregroundStyle(Color.MeetPR.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
          if let summary {
            Text(summary)
              .font(.MeetPR.mono(size: MeetPRFontMetrics.size12))
              .foregroundStyle(Color.MeetPR.textTertiary)
          }
        }
        if !isExample {
          Image(systemName: expanded ? "chevron.down" : "chevron.right")
            .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
            .foregroundStyle(Color.MeetPR.textMuted)
        }
      }
      .padding(.horizontal, MeetPRSpacing.point13)
      .padding(.vertical, MeetPRSpacing.point11)
      .frame(minHeight: MeetPRSpacing.minimumHitTarget)
      .contentShape(.rect)
      if isExample {
        row.accessibilityElement(children: .combine)
      } else {
        Button {
          expanded.toggle()
        } label: {
          row
        }
        .buttonStyle(.plain)
        .accessibilityLabel(summary.map { exercise.name + ", " + $0 } ?? exercise.name)
        .accessibilityValue(expanded ? DesignSystemStrings.expanded : DesignSystemStrings.collapsed)
        .accessibilityIdentifier("training.actionSummary.exercise.\(exercise.stableIndex + 1)")
      }
      if expanded {
        VStack(alignment: .leading, spacing: MeetPRSpacing.space1) {
          ForEach(exercise.prescriptionRows) { row in
            HStack(alignment: .firstTextBaseline, spacing: MeetPRSpacing.space2) {
              Text(row.number.formatted())
                .foregroundStyle(Color.MeetPR.textMuted)
              Text(row.text)
                .foregroundStyle(Color.MeetPR.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.MeetPR.mono(size: MeetPRFontMetrics.size13))
          }
        }
        .padding(.horizontal, MeetPRSpacing.point13)
        .padding(.bottom, MeetPRSpacing.point11)
      }
    }
    .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: MeetPRRadius.control))
    .overlay {
      RoundedRectangle(cornerRadius: MeetPRRadius.control)
        .stroke(Color.MeetPR.borderSubtle, lineWidth: 1)
    }
  }

  private var summary: String? {
    if let prescriptionSummary = exercise.prescriptionSummary {
      return prescriptionSummary
    }
    guard let row = exercise.rows.first else { return nil }
    let first = row.record
    // Pre-072 record-based summary, unchanged for legacy prescriptions.
    let weight = first.weight.map { numberText($0) + "kg" } ?? "—"
    return StudentStrings.replacing(
      .todayWorkoutScreen020,
      values: [
        "\(weight)", row.draft.prescribed.isFailure ? row.draft.repsText : String(first.reps),
        "\(exercise.rows.count)",
      ])
  }

  private func numberText(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...2)))
  }
}

private struct TodayWorkoutExerciseList: View {
  let exercises: [TodayWorkoutPresentation.Exercise]
  @Binding var collapsedExercises: [UUID: Bool]
  var viewModel: TodayWorkoutViewModel?
  var editable = false
  let onEdit: (TodayWorkoutPresentation.Row) -> Void
  let onVideoAction: (TodayWorkoutPresentation.Row) -> Void

  var body: some View {
    ForEach(exercises) { exercise in
      if let viewModel, editable,
        exercise.rows.first?.draft.isAccessory == true
          || exercise.rows.contains(where: { $0.draft.prescribed.hasUnspecifiedLoad })
      {
        VStack(alignment: .leading, spacing: MeetPRSpacing.space2) {
          Text(exercise.name).font(.headline)
          AccessoryLogCard(
            exercise: exercise, viewModel: viewModel,
            unit: viewModel.onboardingProfile?.unitPreference ?? .kg,
            previousLogs: viewModel.accessoryPreviousLogs[exercise.id] ?? [:], onEdit: onEdit)
        }
        .padding(MeetPRSpacing.space3)
        .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: MeetPRRadius.card))
      } else {
        VStack(spacing: MeetPRSpacing.zero) {
          ExerciseCard(
            exercise: exercise.name,
            meta: exercise.cardSubtitle,
            note: exercise.note,
            collapsed: collapsedExercises[exercise.id] ?? exercise.allRecorded,
            sets: exercise.rows.filter { !$0.draft.isExtra }.map(\.record),
            onToggle: { isOpen in
              collapsedExercises[exercise.id] = !isOpen
            },
            onEditSet: { record in
              guard let row = exercise.rows.first(where: { $0.record.index == record.index }) else {
                return
              }
              onEdit(row)
            },
            onVideoAction: { record in
              guard let row = exercise.rows.first(where: { $0.record.index == record.index }) else {
                return
              }
              onVideoAction(row)
            }
          )
          if let viewModel {
            ExtraSetControls(
              exercise: exercise, viewModel: viewModel, editable: editable, onEdit: onEdit
            )
            .padding(.horizontal, MeetPRSpacing.space3)
          }
        }
        .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: MeetPRRadius.card))

      }
    }
  }
}

private struct TodayWorkoutRemainingPill: View {
  let text: String

  var body: some View {
    HStack(spacing: MeetPRSpacing.space2) {
      ClockOutlineIcon()
        .stroke(
          Color.MeetPR.textDim,
          style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
        )
        .frame(width: 15, height: 15)
      Text(text)
        .font(.MeetPR.body(size: MeetPRFontMetrics.size14, weight: .semibold))
    }
    .foregroundStyle(Color.MeetPR.textDim)
    .frame(maxWidth: .infinity)
    .padding(.vertical, MeetPRSpacing.space4)
    .overlay {
      Capsule()
        .stroke(
          Color.MeetPR.borderStrong,
          style: StrokeStyle(lineWidth: 1, dash: [4, 4])
        )
    }
  }
}

private struct MessageIcon: Shape {
  func path(in rect: CGRect) -> Path {
    var path = Path()
    path.move(to: rect.svgPoint(x: 21, y: 15))
    path.addQuadCurve(
      to: rect.svgPoint(x: 19, y: 17),
      control: rect.svgPoint(x: 21, y: 17)
    )
    path.addLine(to: rect.svgPoint(x: 7, y: 17))
    path.addLine(to: rect.svgPoint(x: 3, y: 21))
    path.addLine(to: rect.svgPoint(x: 3, y: 5))
    path.addQuadCurve(
      to: rect.svgPoint(x: 5, y: 3),
      control: rect.svgPoint(x: 3, y: 3)
    )
    path.addLine(to: rect.svgPoint(x: 19, y: 3))
    path.addQuadCurve(
      to: rect.svgPoint(x: 21, y: 5),
      control: rect.svgPoint(x: 21, y: 3)
    )
    path.closeSubpath()
    return path
  }
}

private struct ReadinessIcon: Shape {
  func path(in rect: CGRect) -> Path {
    var path = Path()
    path.move(to: rect.svgPoint(x: 12, y: 20))
    path.addCurve(
      to: rect.svgPoint(x: 4, y: 9),
      control1: rect.svgPoint(x: 9, y: 17),
      control2: rect.svgPoint(x: 4, y: 13)
    )
    path.addCurve(
      to: rect.svgPoint(x: 12, y: 5),
      control1: rect.svgPoint(x: 4, y: 4),
      control2: rect.svgPoint(x: 9, y: 3)
    )
    path.addCurve(
      to: rect.svgPoint(x: 20, y: 9),
      control1: rect.svgPoint(x: 15, y: 3),
      control2: rect.svgPoint(x: 20, y: 4)
    )
    path.addCurve(
      to: rect.svgPoint(x: 12, y: 20),
      control1: rect.svgPoint(x: 20, y: 13),
      control2: rect.svgPoint(x: 15, y: 17)
    )
    return path
  }
}

private struct CameraOutlineIcon: Shape {
  func path(in rect: CGRect) -> Path {
    var path = Path()
    path.addRoundedRect(
      in: rect.svgRect(x: 3, y: 6, width: 13, height: 12),
      cornerSize: CGSize(width: 2, height: 2)
    )
    path.move(to: rect.svgPoint(x: 16, y: 10))
    path.addLine(to: rect.svgPoint(x: 21, y: 8))
    path.addLine(to: rect.svgPoint(x: 21, y: 16))
    path.addLine(to: rect.svgPoint(x: 16, y: 14))
    return path
  }
}

private struct ClockOutlineIcon: Shape {
  func path(in rect: CGRect) -> Path {
    var path = Path()
    path.addEllipse(in: rect.svgRect(x: 3, y: 3, width: 18, height: 18))
    path.move(to: rect.svgPoint(x: 12, y: 8))
    path.addLine(to: rect.svgPoint(x: 12, y: 12))
    path.addLine(to: rect.svgPoint(x: 14.5, y: 13.5))
    return path
  }
}

private struct ChevronUpIcon: Shape {
  func path(in rect: CGRect) -> Path {
    var path = Path()
    path.move(to: rect.svgPoint(x: 18, y: 15))
    path.addLine(to: rect.svgPoint(x: 12, y: 9))
    path.addLine(to: rect.svgPoint(x: 6, y: 15))
    return path
  }
}

extension CGRect {
  fileprivate func svgPoint(x: CGFloat, y: CGFloat) -> CGPoint {
    CGPoint(x: minX + x / 24 * width, y: minY + y / 24 * height)
  }

  fileprivate func svgRect(
    x: CGFloat,
    y: CGFloat,
    width: CGFloat,
    height: CGFloat
  ) -> CGRect {
    CGRect(
      x: minX + x / 24 * self.width,
      y: minY + y / 24 * self.height,
      width: width / 24 * self.width,
      height: height / 24 * self.height
    )
  }
}

/// Secondary entry under 开始第一组 on the pre-start summary card (spec 081):
/// the student trained without the app and wants to quick-log the cursor day.
private struct TodayWorkoutQuickLogEntry: View {
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Label(StudentStrings.localized(.quickLog001), systemImage: "clock.arrow.circlepath")
        .font(.MeetPR.body(size: MeetPRFontMetrics.size14, weight: .semibold))
        .foregroundStyle(Color.MeetPR.goldText)
        .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.minimumHitTarget)
    }
    .buttonStyle(PressScaleButtonStyle())
    .padding(.top, MeetPRSpacing.space1)
    .accessibilityIdentifier("todayWorkout.quickLog")
  }
}

extension TodayWorkoutScreen {
  private var flowSnapshot: TrainingFlowSnapshot {
    guard case .workout(let presentation) = content,
      let flow = presentation.trainingFlow(isEditable: dayState.isEditable)
    else { return TrainingFlowSnapshot(dayID: nil, completed: []) }
    return TrainingFlowSnapshot(dayID: presentation.day.id, completed: flow.completed.map(\.id))
  }
}

// swiftlint:disable file_length type_body_length
import Analytics
import ChatUI
import CoreModels
import DesignSystem
import Foundation
import RepositoryContracts
import SwiftUI

@available(iOS 17.0, macOS 14.0, *)
public struct TodayWorkoutView: View {
  private let isVisible: Bool
  private let studentID: UUID
  private let restTimerSettings: any StudentRestTimerSettingsStoring
  private let plans: any StudentPlanRepository
  private let logs: any StudentTrainingLogRepository
  private let coachRPEReconciler: E1RMCoachRPEReconciler?
  private let planHandoff: TodayWorkoutPlanHandoff?
  private let initialDate: Date?
  private let jumpToTodayToken: Int
  private let uploadFailureDestination: UploadFailureDestination?
  private let uploadFailureNavigationToken: Int
  private let planRevision: Int
  private let planProjectionUpdate: StudentPlanView?
  private let planRefreshRevision: Int
  private let chatRefreshRevision: Int
  private var workoutStartedAt: Binding<Date?>
  private let notifications: StudentNotificationsCoordinator?
  private let onOpenPlanNotification: () -> Void
  private let onPlanChanged: (StudentPlanView) -> Void
  @Environment(SelfTrainStore.self) private var trainingMode: SelfTrainStore?
  @Environment(UpdateNotesSession.self) private var updates: UpdateNotesSession?
  @Environment(PlanNoticeSession.self) private var planNotices: PlanNoticeSession?
  @State private var wasBackgrounded = false
  @State private var pendingNoticeRefresh = false
  @Environment(WeekDateSession.self) private var weekDates: WeekDateSession?
  @Environment(MeetResultStore.self) private var meetResults: MeetResultStore?
  @State private var showsTargetEditor = false
  @Environment(BodyWeightEntryModel.self) private var weightEntry: BodyWeightEntryModel?
  @Environment(ProfileNavigation.self) private var profileNavigation: ProfileNavigation?
  @Environment(\.isStudentPresentationBlocked) private var ancestorPresentationBlocked
  @Environment(\.bindFirstRun) private var bindFirstRun
  @State private var childPresentationBlocked = false
  @State private var workoutModalIsPresented = false
  private let onOpenCoach: () -> Void

  @State private var restRingHeaderBottom: CGFloat = 0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(FinishConfirmationPresentation.self) private var rootConfirmation:
    FinishConfirmationPresentation?
  // Standalone training (e.g. evaluation) has no student tab shell.
  @State private var localConfirmation = FinishConfirmationPresentation()
  @State private var rewardReady = false
  @State private var completionDockTop: CGFloat?
  @State private var viewModel: TodayWorkoutViewModel
  @State private var readinessViewModel: ReadinessCheckinViewModel
  @State private var replay: CompletedVideoReplayModel
  @State private var videoViewModel: VideoAttachmentViewModel
  @State private var handledUploadFailureToken = 0
  @State private var pendingUploadRetryDate: Date?
  @State private var showingCycleOutlook = false
  @State private var weekPosition = TrainingWeekPosition()
  private var selectedDayID: UUID? {
    get { weekPosition.selectedDayID }
    nonmutating set { weekPosition = TrainingWeekPosition(selectedDayID: newValue) }
  }

  @Environment(WorkoutKeypadSession.self) private var keypad: WorkoutKeypadSession?
  @State private var editing: EditingTarget?
  @State private var quickLogRoute: QuickLogRoute?
  @State private var albumSaveFailed = false
  @State private var quickLogToastWeekCode: String?
  @State private var quickLogToastTask: Task<Void, Never>?
  @State private var directCameraTarget: DirectCameraTarget?
  @State private var showingDirectCameraConsent = false
  @State private var permissionPrompt = PermissionNoticePrompt()
  @State private var pendingDirectCameraTarget: DirectCameraTarget?
  @State private var preparingVideoSetID: UUID?
  @State private var showingReadinessSheet = false
  @State private var noteVisit: MessageVisit?
  @State private var exerciseNoteSent = false
  @State private var exerciseNote: ExerciseRefV1?
  @Environment(ExerciseNoteNavigation.self) private var exerciseNavigation: ExerciseNoteNavigation?
  @Environment(WarmupSync.self) private var warmupSync: WarmupSync?
  private let onWarmupVisibility: (Bool) -> Void
  @State private var showingHistory = false
  @State private var historyViewModel: TrainingHistoryViewModel
  @State private var showingNotifications = false
  @State private var conversationID: UUID?
  @State private var blockedSetShares: [SetRefPickerRoute] = []
  @State private var setRefPickerRoute: SetRefPickerRoute?
  @State private var isPreparingSetRefPicker = false
  @State private var setRefEntryErrorMessage: String?
  @State private var reviewCompleted = false
  @State private var started = false
  @State private var gymDayToday = WorkoutDatePolicy.gymDayToday()
  @Environment(\.scenePhase) private var scenePhase
  @State private var collapsedExercises: [UUID: Bool] = [:]

  private let reviewStore: any SessionReviewStore = UserDefaultsSessionReviewStore()

  public init(
    studentID: UUID,
    isVisible: Bool = true,
    setSyncQueue: SetSyncQueue? = nil,
    date: Date? = nil,
    plans: any StudentPlanRepository,
    logs: any StudentTrainingLogRepository,
    e1rm: any E1RMRepository = InMemoryE1RMRepository(),
    onboarding: (any OnboardingProfileReading)? = nil,
    readiness: any ReadinessRepository = InMemoryReadinessRepository(),
    restTimerSettings: any StudentRestTimerSettingsStoring =
      UserDefaultsRestTimerSettingsStore(),
    restTimerActivityController: any RestTimerActivityControlling =
      NoOpRestTimerActivityController(),
    videoUploads: VideoUploadServices? = nil,
    feedbackViewModel: FeedbackInboxViewModel? = nil,
    planHandoff: TodayWorkoutPlanHandoff? = nil,
    jumpToTodayToken: Int = 0,
    uploadFailureDestination: UploadFailureDestination? = nil,
    uploadFailureNavigationToken: Int = 0,
    planRevision: Int = 0,
    planProjectionUpdate: StudentPlanView? = nil,
    planRefreshRevision: Int = 0,
    chatRefreshRevision: Int = 0,
    workoutStartedAt: Binding<Date?> = .constant(nil),
    notifications: StudentNotificationsCoordinator? = nil,
    onOpenPlanNotification: @escaping () -> Void = {},
    onPlanChanged: @escaping (StudentPlanView) -> Void = { _ in },
    onWarmupVisibility: @escaping (Bool) -> Void = { _ in },
    onOpenCoach: @escaping () -> Void = {}
  ) {
    self.isVisible = isVisible
    self.onWarmupVisibility = onWarmupVisibility
    self.studentID = studentID
    self.plans = plans
    self.logs = logs
    if let onboarding {
      self.coachRPEReconciler = E1RMCoachRPEReconciler(
        logs: logs, onboarding: onboarding, plans: plans,
        catalogReader: plans as? any ExerciseCatalogReading,
        e1rm: e1rm
      )
    } else {
      self.coachRPEReconciler = nil
    }
    self.restTimerSettings = restTimerSettings
    self.planHandoff = planHandoff
    self.initialDate = date
    self.jumpToTodayToken = jumpToTodayToken
    self.uploadFailureDestination = uploadFailureDestination
    self.uploadFailureNavigationToken = uploadFailureNavigationToken
    self.planRevision = planRevision
    self.planProjectionUpdate = planProjectionUpdate
    self.planRefreshRevision = planRefreshRevision
    self.chatRefreshRevision = chatRefreshRevision
    self.workoutStartedAt = workoutStartedAt
    self.notifications = notifications
    self.onOpenPlanNotification = onOpenPlanNotification
    self.onPlanChanged = onPlanChanged
    self.onOpenCoach = onOpenCoach

    self._weekPosition = State(initialValue: .init(selectedDayID: planHandoff?.dayID))
    self._viewModel = State(
      initialValue: TodayWorkoutViewModel(
        plans: plans,
        logs: logs,
        e1rm: e1rm,
        setSyncQueue: setSyncQueue,
        onboarding: onboarding,
        restTimerSettings: restTimerSettings,
        restTimerActivityController: restTimerActivityController
      )
    )
    self._historyViewModel = State(
      initialValue: TrainingHistoryViewModel(plans: plans, logs: logs, e1rm: e1rm))
    self._readinessViewModel = State(initialValue: ReadinessCheckinViewModel(repo: readiness))
    let services = videoUploads ?? .demo()
    self._replay = State(
      initialValue: CompletedVideoReplayModel(services: services, feedback: feedbackViewModel))
    self._videoViewModel = State(
      initialValue: VideoAttachmentViewModel(manager: services.manager)
    )
  }

  init(
    studentID: UUID,
    date: Date,
    plans: any StudentPlanRepository,
    logs: any StudentTrainingLogRepository,
    preloadedViewModel: TodayWorkoutViewModel,
    notifications: StudentNotificationsCoordinator? = nil,
    started: Bool = false
  ) {
    self.init(
      studentID: studentID,
      date: date,
      plans: plans,
      logs: logs,
      notifications: notifications
    )
    _viewModel = State(initialValue: preloadedViewModel)
    _started = State(initialValue: started)
  }

  private var skipCoach: String? {
    guard trainingMode?.coachVisible != false,
      selectedDayID == nil || selectedDayID == viewModel.currentDay?.id
    else { return nil }
    let title = StudentStrings.localized(.exerciseCoach)
    if viewModel.isSkipDemo { return title }
    guard let coach = notifications?.activeCoach else { return nil }
    let name = coach.coachDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
    if name.isEmpty { return title }
    if Locale.current.language.languageCode?.identifier == "zh", !name.hasSuffix(title) {
      return name + title
    }
    return name
  }

  public var body: some View {
    workoutContent
      .modifier(
        DaySkipPresentation(model: viewModel, coach: skipCoach, onDismiss: workoutModalDidDismiss)
      )
      .onChange(of: notifications?.coachConversation?.lastMessageAt) { _, _ in
        Task { await refreshWorkoutPlan(fromChat: true) }
      }
      .onChange(of: chatRefreshRevision) { _, _ in
        Task { await refreshWorkoutPlan(fromChat: true) }
      }
      .onChange(of: safeHandoffBoundary && viewModel.canResumeSkipRefresh) { _, resume in
        if resume { Task { await refreshWorkoutPlan(fromChat: true) } }
      }
      .onChange(of: viewModel.skipSession.toast) { _, message in
        if message != nil, selectedDayID != currentDay?.id { selectedDayID = currentDay?.id }
      }
      .task(id: viewModel.skipSession.toast) {
        guard viewModel.skipSession.toast != nil else { return }
        try? await Task.sleep(for: .seconds(2))
        if !Task.isCancelled { viewModel.skipSession.toast = nil }
      }
      .overlay {
        if let weekDates, isVisible, weekDates.canUndo || weekDates.notice != nil {
          WeekDateToast(
            session: weekDates, dockTop: completionDockTop,
            ringVisible: restRingAvailable,
            restore: { position in
              weekPosition.monday = position.monday
              if viewModel.canBrowsePlan && safeHandoffBoundary {
                weekPosition.selectedDayID = position.selectedDayID
              }
            })
        }
      }
      .onChange(of: viewModel.displayedPlan) { _, _ in weekDates?.validateCalendar() }
      .onChange(of: weekDates?.selectionRevision) { _, _ in
        guard !viewModel.planDays.contains(where: { $0.id == selectedDayID }) else { return }
        selectedDayID = viewModel.currentDay?.id
      }
      .onChange(of: viewModel.warmupRoute != nil, initial: true) { _, visible in
        onWarmupVisibility(visible)
        if visible { keypad?.dismiss() }
      }
      .onChange(of: showingHistory) { _, showing in
        if showing { weekDates?.commit() }
      }
      .overlay {
        if let message = viewModel.skipSession.toast, isVisible {
          PlanNoticeToast(text: message, dockTop: completionDockTop)
        } else if let day = currentDay, viewModel.confirmedOpenSetsDayID == day.id, isVisible {
          PlanNoticeToast(text: StudentStrings.localized(.openSetsDone), dockTop: completionDockTop)
        } else if let planNotices, let toast = planNotices.toast, isVisible {
          PlanNoticeToast(
            text: PlanNoticeText(toast, coach: nil).toast, dockTop: completionDockTop)
        }
      }
      .task(id: viewModel.confirmedOpenSetsDayID) {
        guard viewModel.confirmedOpenSetsDayID != nil else { return }
        try? await Task.sleep(for: .seconds(2))
        if !Task.isCancelled { viewModel.clearFinishedOpenSets() }
      }
      .task(id: planNotices?.toast) {
        guard let planNotices, planNotices.toast != nil else { return }
        try? await Task.sleep(for: .seconds(2))
        if !Task.isCancelled { planNotices.clearToast() }
      }
      .task(id: noticeOpportunity) {
        await noticeOpportunity.present(plans: planNotices, updates: updates)
      }
      .sheet(isPresented: $showsTargetEditor, onDismiss: workoutModalDidDismiss) {
        if let meetResults { TargetMeetEditorSheet(store: meetResults) }
      }
      #if MEETPR_VBT
        .alert(SpeedCopy.saveFailed.text, isPresented: $videoViewModel.speedSaveFailed) {
          Button(SpeedCopy.okay.text) {}
        }
      #endif
      .alert(StudentStrings.localized(.cameraRecorderView013), isPresented: $albumSaveFailed) {
        Button(DesignSystemStrings.done) {}
      }
      .onPreferenceChange(TrainingPresentationBlockedKey.self) { childPresentationBlocked = $0 }
      .onChange(of: hasRequestedWorkoutModal, initial: true) { _, requested in
        if requested { workoutModalIsPresented = true }
      }
      .onPreferenceChange(RestRingHeaderBottomKey.self) { restRingHeaderBottom = $0 }
      .overlay {
        RestTimerOverlay(
          session: viewModel.restRing,
          available: isVisible && restRingAvailable,
          hidden: keypad?.current != nil || editing != nil || viewModel.warmupRoute != nil,
          hasOtherPresentation: restRingPresentationBlocked || updates?.isPresented == true
            || planNotices?.presented != nil,
          seconds: viewModel.currentRestSeconds,
          headerBottom: restRingHeaderBottom, dockTop: completionDockTop)
      }
      .modifier(
        ExerciseNotePresentation(
          reference: $exerciseNote, onDismiss: dismissExerciseNote
        ) { reference in
          ExerciseNoteSheet(reference: reference) { note in
            let submitted = noteVisit?.confirmed()
            guard let notifications, let chat = notifications.chatContext else {
              submitted?.record("failed")
              return false
            }
            let result = await notifications.openExerciseNoteConversation()
            guard case .opened(let id) = result else {
              submitted?.record("failed")
              return false
            }
            let clientID = chat.sendCoordinator.sendExerciseNote(
              in: id, reference: reference, note: note,
              english: Locale.current.language.languageCode?.identifier == "en", visit: submitted)
            if await chat.sendCoordinator.contentWasBlocked(in: id, clientID: clientID) {
              throw ChatRepositoryError.contentBlocked
            }
            noteVisit = nil
            exerciseNoteSent = true
            return true
          }
        }
      )
      .overlay(alignment: .top) {
        if exerciseNoteSent {
          Text(StudentStrings.localized(.allDaySent))
            .padding().background(Color.MeetPR.surfaceCard, in: .capsule)
            .task {
              try? await Task.sleep(for: .seconds(3))
              exerciseNoteSent = false
            }
        }
      }
      .onChange(of: safeHandoffBoundary) { _, _ in
        viewModel.invalidatePlanNavigation()
      }
      .onChange(of: canPresentTrainingNotice) { _, eligible in
        if eligible, pendingNoticeRefresh {
          pendingNoticeRefresh = false
          Task { await refreshWorkoutPlan() }
        }
      }
      .onChange(of: exerciseNavigation?.reference) { _, reference in
        guard let reference else { return }
        Task {
          defer { exerciseNavigation?.reference = nil }
          do {
            guard let plan = try await plans.fetchCurrentPlan(studentID: studentID),
              let day = ExerciseNoteDayResolver.resolve(reference, days: plan.days)
            else {
              setRefEntryErrorMessage = StudentStrings.localized(.allDayUnavailable)
              return
            }

            selectedDayID = day.id
            await loadWorkout(for: day.id, preloadedPlan: plan)
          } catch {
            setRefEntryErrorMessage = StudentStrings.localized(.allDayUnavailable)
          }
        }
      }
      .modifier(FinishConfirmationHost(presentation: localConfirmation))
  }

  // One initializer keeps all existing screen bindings and callbacks together.
  // swiftlint:disable:next function_body_length
  private func makeWorkoutScreen() -> TodayWorkoutScreen<TrainingWeekStrip> {
    TodayWorkoutScreen(
      content: screenContent,
      weekCode: weekCode,
      dayState: selectedDayState,
      reviewCompleted: reviewCompleted,
      unreadCount: notifications?.totalUnreadCount ?? 0,
      showsNotifications: false,
      coachName: notifications?.activeCoach?.coachDisplayName
        ?? StudentStrings.localized(.todayWorkoutView001),
      showsAskCoach: showsSetRefEntry,
      isPreparingAskCoach: isPreparingSetRefPicker,
      collapsedExercises: $collapsedExercises,
      sequenceContent: TrainingWeekStrip(
        page: sequencePage, position: $weekPosition, today: gymDayToday,
        openSetCount: viewModel.openSetCount, editing: weekEditing,
        onTurn: { weekDates?.turnedCalendarPage() },
        previousPlan: viewModel.adjacentPlan(forward: false) == nil
          ? nil : { turnPlan(forward: false) },
        nextPlan: viewModel.adjacentPlan(forward: true) == nil ? nil : { turnPlan(forward: true) }),
      onBackToToday: returnToCurrentDay,
      onRefresh: {
        Task { await reloadCurrentDay() }
      },
      onHistory: { showingHistory = true },
      onReadiness: {
        showingReadinessSheet = true
      },
      onNotifications: {
        onOpenCoach()
      },
      onMessageCoach: {
        onOpenCoach()
      },
      onAskCoach: openSetRefPicker,
      onStart: {
        started = true
      },
      onQuickLog: openQuickLog,
      onEdit: openEditor,
      onVideoAction: openVideoAction,
      onComplete: completeTraining,
      accessoryViewModel: viewModel,
      accessoryPreviousLogs: viewModel.accessoryPreviousLogs,
      sequencePage: sequencePage,
      gymDayToday: gymDayToday,
      completionDockTop: completionDockTop,
      videoFailureCount: videoFailurePresentation.failureCount,
      onRetryVideos: retryDayVideos,
      videoCompletion: videoCompletionPresentation,
      onExerciseNote: openExerciseNote,
      onRefreshAsync: { await reloadCurrentDay() },
      weightEntry: weightEntry, studentID: studentID,
      showsTargetEditor: meetResults == nil ? .constant(false) : $showsTargetEditor,
      emptyState: trainingEmptyState,
      showsCoach: notifications != nil,
      onEditProfile: { profileNavigation?.destination = .about },
      handoffSummary: viewModel.handoff?.plans.first { $0.id == viewModel.displayedPlan?.cycleID },
      browsingUpcoming: viewModel.isPreviewingPlan,
      showsReturnToCurrent: viewModel.isPreviewingPlan || viewModel.browsingPastPlan,
      restRingVisible: restRingAvailable,
      onCycleOutlook: viewModel.showsCycleOutlook ? { showingCycleOutlook = true } : nil

    )
  }

  // A separate opaque result bounds SwiftUI type checking of the presentation chain.
  // swiftlint:disable:next function_body_length
  private func workoutBase() -> some View {
    NavigationStack {
      makeWorkoutScreen()
        #if os(iOS)
          .toolbar(.hidden, for: .navigationBar)
        #endif
        .onChange(of: videoCompletionRevision) { _, _ in
          Task { await viewModel.receiveVideoCompletion() }
        }
        .navigationDestination(item: $viewModel.warmupRoute) { route in
          if let day = viewModel.warmupDay(for: route), let routine = viewModel.warmup(for: day) {
            WarmupPage(presentation: WarmupPresentation(routine), finish: viewModel.finishWarmup)
          } else {
            Color.clear.onAppear { viewModel.warmupRoute = nil }
          }
        }
        .navigationDestination(isPresented: $showingHistory) {
          AllHistoryScreen(viewModel: historyViewModel, studentID: studentID)
        }

    }
    .preference(key: CalendarTabBarHiddenKey.self, value: showingHistory ? [.training] : [])
    .environment(replay)
    .environment(videoViewModel)
    .modifier(
      VideoMissingFileHost(
        model: videoViewModel, enabled: editing == nil,
        speedContext: { video in
          let draft =
            videoViewModel.matchingDraft(for: video, in: viewModel)
            ?? viewModel.currentDrafts?.first(where: { $0.loggedSetID == video.setLogID })
          guard let row = draft else { return nil }
          return BarSpeedReplacement(
            video: video, set: viewModel.barSpeedSet(row, student: studentID), badge: row.videoBadge
          )
        },
        context: missingVideoContext,
        onDismiss: workoutModalDidDismiss,
        onRestored: {
          await videoViewModel.retryFailures(
            studentID: studentID, workout: viewModel, trainingDate: selectedTrainingDate,
            afterReplacement: true)
        })
    )
    .modifier(CompletedVideoReplayHost(model: replay, onDismiss: workoutModalDidDismiss))
    .task { await replay.load(studentID: studentID) }
    .safeAreaInset(edge: .bottom) {
      VStack(spacing: 0) {
        if viewModel.warmupRoute == nil, case .workout(let presentation) = screenContent {
          let filling = viewModel.completionPhase == .celebration
          let dockContent: TrainingCompletionDockContent =
            filling && !showingHistory
            ? .finishToday
            : presentation.completionDock(
              dayState: selectedDayState, showingHistory: showingHistory,
              waitingForVideos: videoCompletionPresentation?.waiting == true)
          if dockContent != .none {
            TrainingCompletionDock(
              content: dockContent,
              progress: presentation.setProgress,
              finishing: filling && presentation.setProgress.remaining == 0,
              showOpenSets: viewModel.openSetCount(for: presentation.day) > 0,
              isPast: !isEditable,
              onComplete: completeTraining,
              onUndoCompletion: {
                Task { _ = await viewModel.undoCurrentDayCompletion() }
              },
              onShowReview: {
                ReviewTelemetry.shared.record(
                  .open, entry: .dock, day: presentation.day.id, student: studentID)
                viewModel.showReview(of: presentation.day.id)
              },
              isUndoDisabled: viewModel.isCompletionMutationInFlight
                || viewModel.setSyncQueue?.completionGate.pendingDays.contains(presentation.day.id)
                  == true,
              coordinator: viewModel.setSyncCompletion,
              onRetrySets: viewModel.retryRejectedSets,
              videoCompletion: videoCompletionPresentation, onRetryVideos: retryDayVideos
            )
            .id(presentation.day.id)
            .disabled(
              dockContent == .finishToday
                && (filling || viewModel.allDayWriting || viewModel.isCompletionMutationInFlight)
            )
            .onGeometryChange(for: CGFloat.self) {
              $0.frame(in: .global).minY
            } action: {
              completionDockTop = $0
            }
            .onChange(
              of: isVisible && viewModel.completionPhase == nil && !workoutModalIsPresented
                ? presentation.reviewDayID(for: dockContent) : nil,
              initial: true
            ) { _, day in
              if let day {
                ReviewTelemetry.shared.record(.shown, entry: .dock, day: day, student: studentID)
              }
            }
            .onDisappear { completionDockTop = nil }
          }
        }

      }
    }
  }

  private var confirmationOnScreen: Bool {
    (rootConfirmation ?? localConfirmation).model === viewModel
  }

  // Keep the write and the sync/rollback paths independent of presentation timing.
  private var visibleCompletion: Binding<WorkoutCompletionFlowPhase?> {
    Binding(
      get: {
        guard !confirmationOnScreen, editing?.attachment == nil,
          viewModel.completionDayID == currentDay?.id
        else { return nil }
        if viewModel.completionPhase == .celebration && !reduceMotion && !rewardReady { return nil }
        return viewModel.completionPhase
      },
      set: { viewModel.completionPhase = $0 })
  }

  private var workoutContent: some View {
    let entries = workoutBase()
      .allowsHitTesting(viewModel.completionPhase != .celebration)
      .task(id: viewModel.completionPhase) {
        rewardReady = false
        guard viewModel.completionPhase == .celebration, !reduceMotion else { return }
        do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
        rewardReady = true
      }
      .onChange(of: viewModel.finishConfirmation, initial: true) { _, _ in
        (rootConfirmation ?? localConfirmation).update(for: viewModel, reduceMotion: reduceMotion)
      }
      #if os(iOS)
        .fullScreenCover(item: $editing, onDismiss: workoutModalDidDismiss) { target in
          setEntry(for: target)
        }
      #else
        .sheet(item: $editing, onDismiss: workoutModalDidDismiss) { target in
          setEntry(for: target)
        }
      #endif
      #if os(iOS)
        .fullScreenCover(
          item: $quickLogRoute, onDismiss: workoutModalDidDismiss, content: quickLogSheet)
      #else
        .sheet(item: $quickLogRoute, onDismiss: workoutModalDidDismiss) { route in
          quickLogSheet(for: route)
        }
      #endif
      #if os(iOS)
        .fullScreenCover(
          item: visibleCompletion, onDismiss: workoutModalDidDismiss
        ) { phase in
          completionFlow(phase: phase)
        }
      #else
        .sheet(
          item: visibleCompletion, onDismiss: workoutModalDidDismiss,
          content: completionFlow)
      #endif
      .sheet(isPresented: $showingCycleOutlook, onDismiss: workoutModalDidDismiss) {
        CycleOutlookSheet(model: viewModel) { dayID in
          showingCycleOutlook = false

          TodayWorkoutSelectionResolver.selectCycleDay(
            dayID, plan: viewModel.displayedPlan, selectedDayID: &selectedDayID)
        }
      }
      .sheet(isPresented: $showingReadinessSheet, onDismiss: workoutModalDidDismiss) {
        ReadinessCheckinSheet(
          studentID: studentID,
          viewModel: readinessViewModel,
          prefill: readinessPrefill,
          onClose: { showingReadinessSheet = false }
        )
        .presentationDetents([.large])
      }
      .alert(StudentStrings.localized(.todayWorkoutView002), isPresented: actionErrorPresented) {
        Button(StudentStrings.localized(.todayWorkoutView003), role: .cancel) {
          viewModel.clearActionError()
        }
      } message: {
        Text(viewModel.actionErrorMessage ?? "")
      }
      .alert(StudentStrings.trainingShareFailed, isPresented: setRefEntryErrorPresented) {
        Button(StudentStrings.acknowledge, role: .cancel) {
          setRefEntryErrorMessage = nil
        }
      } message: {
        Text(setRefEntryErrorMessage ?? "")
      }
    let shares =
      entries
      .onChange(of: canRestoreSetShare) { _, ready in
        if ready { setRefPickerRoute = blockedSetShares.removeFirst() }
      }
      .sheet(item: $setRefPickerRoute, onDismiss: workoutModalDidDismiss, content: setSharePicker)
      .permissionNotices(permissionPrompt)
    return
      shares
      .alert(VideoPrivacyCopy.consentTitle, isPresented: $showingDirectCameraConsent) {
        Button(VideoPrivacyCopy.consentAgree) {
          videoViewModel.recordConsent()
          if let target = pendingDirectCameraTarget { presentRecorder(target) }
          pendingDirectCameraTarget = nil
        }
        Button(VideoPrivacyCopy.consentDecline, role: .cancel) {
          pendingDirectCameraTarget = nil
        }
      } message: {
        Text(VideoPrivacyCopy.consentBody)
      }
      .alert(StudentStrings.localized(.todayWorkoutView009), isPresented: videoRetryErrorPresented)
    {
      Button(StudentStrings.localized(.todayWorkoutView003), role: .cancel) {
        videoViewModel.clearRetryError()
      }
    } message: {
      Text(videoViewModel.retryErrorMessage ?? "")
    }
      #if os(iOS)
        .fullScreenCover(
          item: $directCameraTarget, onDismiss: workoutModalDidDismiss,
          content: directCamera)
      #endif
      .onChange(of: scenePhase) { _, phase in
        guard phase == .active else {
          viewModel.swipeHint.cancel()
          if phase == .background {
            wasBackgrounded = true
            planNotices?.invalidate()
          }
          return
        }
        if wasBackgrounded {
          wasBackgrounded = false
          planNotices?.returnFromBackground(now: .now)
        }
        let today = WorkoutDatePolicy.gymDayToday()
        if today != gymDayToday, isVisible, safeHandoffBoundary, weekDates?.calendar == nil {

          Task { await enterTrainingIfSafe() }
        }
        gymDayToday = today
      }
      .onChange(of: bindFirstRun?.request) { old, request in
        planNotices?.connect(studentID: studentID, request: request)
        if old?.id != request?.id, request != nil { Task { await enterTrainingIfSafe() } }
      }
      .task {
        viewModel.connectWarmups(studentID: studentID, session: warmupSync)
        if warmupSync == nil { viewModel.warmups?.start(network: UploadNetworkMonitor()) }
        planNotices?.connect(studentID: studentID, request: bindFirstRun?.request)
        viewModel.planNotices = planNotices
        viewModel.weekDates = weekDates
        weekDates?.workout = viewModel
        viewModel.restRing.context = { [weak viewModel = viewModel] in
          (viewModel?.currentDay?.id, viewModel?.currentRestExercise)
        }
        videoViewModel.workoutForRetries = viewModel
        let videos = videoViewModel
        let replays = replay
        viewModel.telemetry.hasVideo = { [weak videos, weak replays] draft in
          if let id = draft.loggedSetID {
            if videos?.rowStates[id] != nil { return true }
            if replays?.videos.contains(where: { $0.setLogID == id }) == true { return true }
          }
          return videos?.rowStates.values.contains {
            $0.attachment.pendingDraftID == draft.id
          } == true
        }
        gymDayToday = WorkoutDatePolicy.gymDayToday()
        let isFirstLoad = viewModel.state == .idle
        if isFirstLoad {
          await loadWorkout(
            for: selectedDayID,
            preloadedPlan: handedOffPlan(for: selectedDayID)
          )
          resolveInitialSelectionIfNeeded()
        }
        await videoViewModel.start(studentID: studentID)
        await videoViewModel.resumePendingAttachments(workout: viewModel, studentID: studentID)
        viewModel.accessoryVideosLoaded = videoViewModel.hasLoadedAttachments
        if uploadFailureNavigationToken > 0 {
          openUploadFailureDestination()
        }
      }
      .onChange(of: viewModel.state) { _, _ in
        Task {
          await videoViewModel.resumePendingAttachments(workout: viewModel, studentID: studentID)
        }
      }
      .onChange(of: videoViewModel.hasLoadedAttachments) { _, loaded in
        viewModel.accessoryVideosLoaded = loaded
      }
      .onChange(of: viewModel.currentDay?.id, initial: true) { _, _ in
        if isVisible { viewModel.enterTrainingPage() }
      }
      .onChange(of: isVisible) { _, visible in
        if !visible {
          viewModel.leaveTrainingPage()
          if viewModel.automaticRepsRow != nil { keypad?.cancel() }
          weekDates?.commit()

          viewModel.setSyncCompletion?.reset()
        } else {
          viewModel.enterTrainingPage()
          Task { await enterTrainingIfSafe() }
        }
      }
      .onChange(of: selectedDayID) { _, newDayID in
        guard newDayID != viewModel.currentDay?.id else { return }
        viewModel.prepareForWorkoutSelection(dayID: newDayID, studentID: studentID)
        viewModel.setSyncCompletion?.reset()
        if editing?.attachment == nil { editing = nil }
        started = false
        collapsedExercises = [:]
        Task {
          await loadWorkout(
            for: newDayID,
            preloadedPlan: handedOffPlan(for: newDayID)
          )
          if let retryDate = pendingUploadRetryDate,
            retryDate == currentWorkout?.day.scheduledDate
          {
            pendingUploadRetryDate = nil
            await videoViewModel.retryFailures(studentID: studentID, workout: viewModel)
          }
        }
      }
      .onChange(of: planHandoff?.id) { _, _ in
        guard let planHandoff else { return }

        started = false
        let previousSelection = selectedDayID
        TodayWorkoutSelectionResolver.receive(
          planHandoff, selectedDayID: &selectedDayID, days: viewModel.planDays)
        guard previousSelection == selectedDayID else { return }
        guard let plan = handedOffPlan(for: selectedDayID) else { return }
        Task {
          await loadWorkout(for: selectedDayID, preloadedPlan: plan)
        }
      }
      .onChange(of: jumpToTodayToken) { _, _ in
        // External routes clear only the ephemeral in-process start flag. The
        // presentation still resumes recording when real logs already exist;
        // zero-log days alone return to the explicit pre-start state.
        started = false

        Task { await enterTrainingIfSafe() }
      }
      .onChange(of: uploadFailureNavigationToken) { _, token in
        guard token > 0 else { return }
        openUploadFailureDestination()
      }
      .onChange(of: planRevision) { _, _ in
        if !viewModel.tracksDaySkip, editing?.attachment == nil { editing = nil }
        Task { if safeHandoffBoundary { await loadWorkout(for: selectedDayID) } }
      }
      .onChange(of: planProjectionUpdate) { _, plan in
        guard let plan else { return }
        viewModel.applyPlanProjection(plan)
      }
      .onChange(of: planRefreshRevision) { _, _ in
        gymDayToday = WorkoutDatePolicy.gymDayToday()
        Task { await refreshWorkoutPlan() }
      }
      .onChange(of: viewModel.completionRevision) { _, _ in
        if let plan = viewModel.planProjection {
          onPlanChanged(plan)
        }
      }
      .overlay(alignment: .top) {
        if let quickLogToastWeekCode {
          MeetPRToastCapsule(
            emphasizedText: quickLogToastWeekCode,
            trailingText: StudentStrings.localized(.quickLog027)
          )
          .padding(.top, MeetPRSpacing.space3)
        }
      }
      .onDisappear {
        if warmupSync == nil { viewModel.warmups?.stop() }
        viewModel.cancelExerciseAdvance()
        weekDates?.commit()
        viewModel.setSyncCompletion?.reset()
        quickLogToastTask?.cancel()
      }
  }

  private func openUploadFailureDestination() {
    guard let destination = uploadFailureDestination,
      handledUploadFailureToken != uploadFailureNavigationToken
    else { return }
    handledUploadFailureToken = uploadFailureNavigationToken
    let targetDayID = viewModel.planDays.first {
      PlanCalendarDayIdentity.matches(
        planDate: $0.scheduledDate,
        selectedDate: destination.trainingDate,
        selectedCalendar: .current
      )
    }?.id
    pendingUploadRetryDate = targetDayID == selectedDayID ? nil : destination.trainingDate

    selectedDayID = targetDayID
    Task {
      await videoViewModel.retryFailures(studentID: studentID, workout: viewModel)
    }
  }

  @ViewBuilder
  func completionFlow(phase: WorkoutCompletionFlowPhase) -> some View {
    if let workout = currentWorkout, workout.day.id == viewModel.completionDayID {
      let presentation = WorkoutCompletionPresentation(
        day: workout.day,
        drafts: workout.drafts,
        references: viewModel.exerciseReferences,
        weekCode: weekCode,
        coachName: notifications?.activeCoach?.coachDisplayName,
        isSendingToCoach: viewModel.isCompletionSending,
        streak: nil
      )
      WorkoutCompletionFlowView(
        presentation: presentation,
        studentID: studentID, dayID: workout.day.id,
        initialPhase: phase,
        onFinish: {
          guard viewModel.completionDayID == workout.day.id, currentDay?.id == workout.day.id
          else { return }
          viewModel.completionPhase = nil
          let waitingForVideos =
            viewModel.setSyncQueue?.completionGate.videoWait(dayID: workout.day.id) != nil
          if waitingForVideos {
            retryDayVideos()
          }
          markReviewCompleted(
            for: workout.day.scheduledDate,
            setCount: workout.drafts.count
          )
        }
      )
    } else {
      Color.MeetPR.bgBase
    }
  }

  private var trainingEmptyState: TrainingEmptyStatePresentation? {
    if viewModel.isPreviewingPlan { return nil }
    guard viewModel.state != .idle, viewModel.state != .loading else { return nil }
    if case .error = viewModel.state { return nil }
    // Pending video/set delivery continues to own the visible day until acknowledged.
    if let day = currentDay,
      viewModel.setSyncQueue?.completionGate.pendingDays.contains(day.id) == true
    {
      return nil
    }
    return viewModel.trainingEmptyState
  }

  private var screenContent: TodayWorkoutScreen<TrainingWeekStrip>.Content {
    switch viewModel.state {
    case .idle, .loading:
      if let workout = handedOffWorkout(for: selectedDayID) {
        .workout(
          TodayWorkoutPresentation(
            day: workout.day,
            drafts: workout.drafts,
            references: [:],
            videoStates: [:],
            suggestionOutcomes: [:],
            started: started
          )
        )
      } else {
        .loading
      }
    // One pattern, one branch: .loaded → .recording → .loaded round-trips
    // during every persist. Keeping one structural identity prevents SwiftUI
    // from dismissing and re-presenting SetEntrySheet with reset fields.
    case .loaded(let day, let drafts), .recording(let day, let drafts, _):
      .workout(
        TodayWorkoutPresentation(
          day: viewModel.displayedPlan?.days.first { $0.id == day.id } ?? day,
          drafts: drafts,
          references: viewModel.exerciseReferences,
          videoStates: videoStates(for: drafts),
          suggestionOutcomes: suggestionOutcomes(for: drafts),
          started: started
        )
      )
    case .noPlan:
      .noPlan
    case .error(let message):
      .error(message)
    }
  }

  private func suggestionOutcomes(
    for drafts: [TodayWorkoutViewModel.SetRowDraft]
  ) -> [UUID: SetWeightSuggestionOutcome] {
    Dictionary(
      uniqueKeysWithValues: drafts.map {
        ($0.id, viewModel.weightSuggestionOutcome(forSetID: $0.id))
      }
    )
  }

  private var currentWorkout: (day: StudentPlanDay, drafts: [TodayWorkoutViewModel.SetRowDraft])? {
    switch viewModel.state {
    case .loaded(let day, let drafts), .recording(let day, let drafts, _):
      (day, drafts)
    case .idle, .loading:
      handedOffWorkout(for: selectedDayID)
    case .noPlan, .error:
      nil
    }
  }

  private var currentDay: StudentPlanDay? {
    currentWorkout?.day
  }

  private var restRingAvailable: Bool {
    guard let currentDay, viewModel.currentRestExercise != nil else { return false }
    return isEditable || viewModel.openSetCount(for: currentDay) > 0
  }

  private var isEditable: Bool {
    guard !viewModel.pastDayIsReadOnly, let currentDay else {
      return false
    }
    return viewModel.canWrite(currentDay)
  }

  private var selectedDayState: TodayWorkoutDayState {
    guard let currentDay else { return .current }
    if currentDay.completedAt != nil {
      return .completed(canUndo: canUndoCurrentDay, editable: isEditable)
    }
    return isEditable
      ? .current : .upcoming(previousDay: StudentPlanSequence(days: viewModel.planDays).cursorDay)
  }

  private var canUndoCurrentDay: Bool {
    guard let currentDay,
      viewModel.setSyncQueue?.completionGate.pendingDays.contains(currentDay.id) != true
    else { return false }
    return FlexibleTrainingDay.canUndo(currentDay.id, days: viewModel.planDays, now: Date())
  }

  private var weekEditing: WeekDateEditing? {
    guard let weekDates, !viewModel.isPreviewingPlan, !viewModel.browsingPastPlan,
      let plan = viewModel.displayedPlan, plan.dateWindow != nil,
      plan.days.contains(where: { $0.completedAt == nil }),
      !weekDates.isSaving(planID: plan.cycleID)
    else { return nil }
    return WeekDateEditing(session: weekDates, workout: viewModel, position: $weekPosition) {
      safeHandoffBoundary && !started
    }
  }

  struct NoticeOpportunity: Equatable {
    let eligible: Bool
    let coached: Bool
    let updatesReady: Bool
    var phoneReady = false
    var phoneDisabled = false
    let revision: Int?
    let bound: Bool
    let noPlan: Bool
    let inProgress: Bool
    let dateBlocksUpdates: Bool
    var daySkipEnabled = false

    @MainActor
    static func dateBlocksUpdates(_ session: WeekDateSession?, plan: StudentPlanView?) -> Bool {
      guard let session else { return false }
      if session.canUndo || (session.failure && session.notice != nil) { return true }
      guard let plan else { return false }
      if session.isSaving(planID: plan.cycleID) { return true }
      // Turning the page commits the previous plan before loading the adjacent one.
      return plan.handoff?.plans.contains { session.isSaving(planID: $0.id) } == true
    }

    @MainActor
    func present(plans: PlanNoticeSession?, updates: UpdateNotesSession?) async {
      let reserved =
        await plans?.presentIfNeeded(eligible: eligible && updates?.blocksPlan != true) == true
      guard !Task.isCancelled else { return }
      updates?.consider(
        eligible: eligible && !inProgress && !dateBlocksUpdates,
        bound: bound, planPresented: plans?.presented != nil,
        planReserved: reserved && !noPlan, coached: coached, daySkipEnabled: daySkipEnabled)
    }
  }

  private var noticeOpportunity: NoticeOpportunity {
    .init(
      eligible: canPresentTrainingNotice, coached: trainingMode?.coachVisible != false,
      updatesReady: updates?.ready == true, phoneReady: updates?.phoneReady == true,
      phoneDisabled: updates?.phone?.status == .disabled,
      revision: planNotices?.revision, bound: planNotices?.request != nil,
      noPlan: viewModel.state == .noPlan,
      inProgress: viewModel.currentDay?.completedAt == nil
        && viewModel.currentDrafts?.contains(where: {
          $0.hasSavedRecord && !$0.assumed && $0.filledBy == nil
        }) == true,
      dateBlocksUpdates: NoticeOpportunity.dateBlocksUpdates(
        weekDates, plan: viewModel.planProjection),
      daySkipEnabled: viewModel.currentPlanSkipEnabled)
  }

  private var canPresentTrainingNotice: Bool {
    guard weekDates?.calendar == nil, isVisible, scenePhase == .active,
      viewModel.restRing.model.phase != .running,
      !viewModel.isCompletionMutationInFlight, !viewModel.accessoryBatchInFlight,
      viewModel.accessorySavingIDs.isEmpty, meetResults?.entry == nil,
      !restRingPresentationBlocked, viewModel.restRing.presentation == nil,
      !started, !viewModel.allDayWriting, safeHandoffBoundary, !albumSaveFailed
    else { return false }
    if case .loaded = viewModel.state { return true }
    return viewModel.state == .noPlan
  }

  private var sequencePage: TrainingSequencePage {
    TrainingSequenceLayout.page(
      days: viewModel.weekDays, selectedDayID: selectedDayID,
      monday: weekPosition.monday, defaultDayID: viewModel.defaultDayID)
  }

  private func returnToCurrentDay() {
    Task {
      await viewModel.returnToCurrentPlan(isSafe: { safeHandoffBoundary })
      selectedDayID = viewModel.currentDay?.id
    }
  }

  private func reloadCurrentDay() async {
    await replay.load(studentID: studentID)
    if viewModel.tracksDaySkip {
      await refreshWorkoutPlan()
      if safeHandoffBoundary, !viewModel.isPreviewingPlan, !viewModel.browsingPastPlan {
        await refreshWorkoutDetails()
      }
      return
    }
    if viewModel.isPreviewingPlan || viewModel.browsingPastPlan {
      await viewModel.refreshBrowsingWarmups()
      return
    }
    await loadWorkout(for: nil)
    selectedDayID = currentDay?.id
  }

  private var selectedTrainingDate: Date {
    currentDay?.scheduledDate ?? initialDate ?? Date()
  }

  private var weekCode: String {

    if viewModel.handoff != nil, let currentDay { return "W\(currentDay.weekNumber)" }
    if viewModel.state == .noPlan {
      return "W—"
    }
    let title = TodayWorkoutTitleResolver.title(
      day: currentDay,
      days: viewModel.planDays,
      planContext: viewModel.planContext,
      onboarding: viewModel.onboardingProfile
    )
    return title.split(separator: "·").first.map {
      String($0).trimmingCharacters(in: .whitespaces)
    } ?? StudentStrings.localized(.todayWorkoutView010)
  }

  private func openEditor(_ row: TodayWorkoutPresentation.Row) {
    guard viewModel.canWriteRow(row.draft) else { return }
    editing = EditingTarget(
      id: row.id, draft: row.draft, trainingDate: selectedTrainingDate, attachment: nil)
  }

  private func openQuickLog() {
    guard isEditable, let currentDay, let plan = viewModel.makeQuickLogPlan() else {
      return
    }
    quickLogRoute = QuickLogRoute(
      day: currentDay,
      weekCode: TrainingSequenceText.code(for: currentDay, in: viewModel.planDays),
      plan: plan
    )
  }

  private func quickLogSheet(for route: QuickLogRoute) -> some View {
    QuickLogSheet(
      day: route.day,
      weekCode: route.weekCode,
      plan: route.plan,
      viewModel: viewModel,
      onSuccess: {
        finishQuickLog(weekCode: route.weekCode)
      }
    )
  }

  private func finishQuickLog(weekCode: String) {
    quickLogRoute = nil
    selectedDayID = StudentPlanSequence(days: viewModel.planDays).cursorDay?.id
    quickLogToastTask?.cancel()
    quickLogToastWeekCode = weekCode
    quickLogToastTask = Task {
      try? await Task.sleep(for: .seconds(2))
      guard !Task.isCancelled else { return }
      quickLogToastWeekCode = nil
    }
  }

  private func completeTraining() {
    Task {
      await viewModel.requestFinish()
    }
  }

  private func setEntry(for target: EditingTarget) -> some View {
    AllDayVideoSheet(
      draft: target.draft, viewModel: viewModel, studentID: studentID,
      trainingDate: target.trainingDate, dayID: target.dayID, videoViewModel: videoViewModel,
      attachment: target.attachment, notifications: notifications)
  }

  private func openVideoAction(_ row: TodayWorkoutPresentation.Row) {
    guard viewModel.canWriteRow(row.draft) else { return }
    switch SetVideoButtonDestination.resolve(
      for: videoIndicatorStatus(for: row.draft),
      cameraAvailable: true
    ) {
    case .camera:
      beginDirectCamera(for: row.draft)
    case .details:
      let attachment = videoAttachment(for: row.draft)
      var transaction = Transaction()
      transaction.disablesAnimations = reduceMotion && attachment != nil
      withTransaction(transaction) {
        editing = EditingTarget(
          id: row.id, draft: row.draft, trainingDate: selectedTrainingDate,
          dayID: currentDay?.id, attachment: attachment)
      }
    }
  }

  private var videoCompletionRevision: Int {
    viewModel.setSyncQueue?.videoCompletion?.revision ?? 0
  }

  private var videoCompletionPresentation: VideoCompletionPresentation? {
    guard case .workout(let presentation) = screenContent,
      presentation.day.completedAt == nil
    else { return nil }
    return VideoCompletionPresentation(
      attachments: videoViewModel.rowStates.values.map(\.attachment),
      trainingDate: presentation.day.scheduledDate,
      allSetsDone: presentation.trainingFlow(isEditable: true)?.progress.allDone
        ?? presentation.progress.allDone,
      waiting: viewModel.setSyncQueue?.completionGate.videoWait(dayID: presentation.day.id) != nil,
      scope: viewModel.currentDrafts.map(WorkoutVideoScope.init))
  }

  private var videoFailurePresentation: VideoDeliveryPresentation {
    VideoDeliveryPresentation(
      drafts: viewModel.currentDrafts ?? [], trainingDate: selectedTrainingDate,
      attachments: videoViewModel.rowStates.values.map(\.attachment))
  }

  private func retryDayVideos() {
    let date = selectedTrainingDate
    Task {
      await videoViewModel.retryFailures(
        studentID: studentID, workout: viewModel, trainingDate: date)
    }
  }

  private func missingVideoContext(_ attachment: VideoAttachment) -> String {
    guard
      let draft = viewModel.currentDrafts?.first(where: {
        VideoDeliveryPresentation.attachment(
          for: $0, trainingDate: selectedTrainingDate, in: [attachment]) != nil
      })
    else { return attachment.trainingDate.formatted(date: .abbreviated, time: .omitted) }
    let row = CompletedDayPresentation.Row(
      draft: draft, unit: viewModel.onboardingProfile?.unitPreference ?? .kg,
      videos: [], local: [], trainingDate: selectedTrainingDate)
    let setLabel = HistoryEntriesView.setLabel(forZeroBasedIndex: row.number - 1)
    return "\(draft.displayExerciseName) · \(setLabel) · \(row.result)"
  }

  private func videoStates(
    for drafts: [TodayWorkoutViewModel.SetRowDraft]
  ) -> [UUID: SetRow.VideoState] {
    Dictionary(
      drafts.map { ($0.loggedSetID ?? $0.id, $0) },
      uniquingKeysWith: { first, second in
        (first.recordedAt ?? .distantPast) > (second.recordedAt ?? .distantPast) ? first : second
      }
    ).mapValues(setRowVideoState(for:))
  }

  private func setRowVideoState(
    for draft: TodayWorkoutViewModel.SetRowDraft
  ) -> SetRow.VideoState {
    switch videoIndicatorStatus(for: draft) {
    case .pending, .uploading:
      .uploading
    case .uploaded:
      .uploaded
    case .failed:
      .failed
    case .none:
      .none
    }
  }

  private func videoAttachment(
    for draft: TodayWorkoutViewModel.SetRowDraft
  ) -> VideoAttachment? {
    videoViewModel.pendingRowState(
      draftID: draft.id, trainingDate: selectedTrainingDate, slot: draft.pendingVideoSlot)?
      .attachment
      ?? draft.loggedSetID.flatMap { videoViewModel.rowStates[$0]?.attachment }
      ?? VideoDeliveryPresentation.attachment(
        for: draft, trainingDate: selectedTrainingDate, in: replay.local)
  }

  private func videoIndicatorStatus(
    for draft: TodayWorkoutViewModel.SetRowDraft
  ) -> VideoAttachment.Status? {
    if preparingVideoSetID == draft.id { return .pending }
    guard let attachment = videoAttachment(for: draft) else { return nil }
    return VideoDeliveryPresentation.hasFailure(attachment) ? .failed : attachment.status
  }

  #if os(iOS)
    private func directCamera(for target: DirectCameraTarget) -> CameraRecorderView {
      CameraRecorderView(
        submission: target.submission,
        maxDurationSeconds: videoViewModel.maxDurationSeconds,
        isPresented: Binding(
          get: { directCameraTarget != nil },
          set: { if !$0 { directCameraTarget = nil } }),
        onPicked: { url in
          preparingVideoSetID = target.id
          Task {
            await attachDirectCameraVideo(sourceURL: url, target: target)
          }
        },
        onFailure: { error in
          videoViewModel.reportVideoProcessingFailure(draftID: target.id, error: error)
        },
        badge: {
          viewModel.currentDrafts?.first { $0.id == target.id }?.videoBadge ?? target.badge
        },
        onAlbumSaveFailure: { albumSaveFailed = true },
        allDayFlow: true,
        startVisit: {
          CameraVisit(
            context: viewModel.currentDrafts?.first { $0.id == target.id }?
              .eventContext(day: currentDay?.id) ?? [:])
        }
      )
    }
  #endif

  private var cameraAvailable: Bool {
    #if os(iOS)
      CameraRecorderView.isAvailable
    #else
      false
    #endif
  }

  private func beginDirectCamera(for draft: TodayWorkoutViewModel.SetRowDraft) {
    let target = DirectCameraTarget(
      id: draft.id, trainingDate: selectedTrainingDate, slot: draft.pendingVideoSlot,
      badge: draft.videoBadge,
      submission: VideoSubmission(
        studentID: studentID, target: draft.submissionTarget,
        speedSet: viewModel.barSpeedSet(draft, student: studentID)))
    if videoViewModel.hasConsented {
      presentRecorder(target)
    } else {
      pendingDirectCameraTarget = target
      showingDirectCameraConsent = true
    }
  }

  private func presentRecorder(_ target: DirectCameraTarget) {
    #if os(iOS)
      Task {
        // A denial opens the recorder's existing settings/recovery screen.
        guard await PermissionNotice.record.authorize(using: permissionPrompt) != nil else {
          return
        }
        directCameraTarget = target
      }
    #endif
  }

  private func attachDirectCameraVideo(
    sourceURL: URL,
    target: DirectCameraTarget
  ) async {
    await videoViewModel.attach(
      sourceURL: sourceURL, draftID: target.id, studentID: studentID,
      trainingDate: target.trainingDate, slot: target.slot,
      receipt: target.submission.consume(), speed: target.submission,
      resolveSetLogID: {
        await viewModel.resolveVideoSetLogID(draftID: target.id, trainingDate: target.trainingDate)
      })
    preparingVideoSetID = nil
    #if os(iOS)
      if videoViewModel.processingFailureMessage(forDraftID: target.id) == nil {
        _ = await PermissionNotice.upload.authorize(using: permissionPrompt)
      }
    #endif
  }

  private func markReviewCompleted(for date: Date, setCount: Int) {
    reviewStore.markReviewCompleted(studentId: studentID, date: date)
    reviewCompleted = true

  }

  private var actionErrorPresented: Binding<Bool> {
    Binding(
      get: { viewModel.actionErrorMessage != nil },
      set: { if !$0 { viewModel.clearActionError() } }
    )
  }

  private var canRestoreSetShare: Bool {
    isVisible && !blockedSetShares.isEmpty && !workoutModalIsPresented && !hasRequestedWorkoutModal
      && !confirmationOnScreen
      && !ancestorPresentationBlocked && !childPresentationBlocked
  }

  @ViewBuilder
  private func setSharePicker(_ route: SetRefPickerRoute) -> some View {
    if let chat = notifications?.chatContext, let setRefSharing = chat.setRefSharing {
      SetRefSharePicker(
        context: setRefSharing,
        conversationID: route.conversationID,
        coordinator: chat.sendCoordinator,
        initialSetLogID: route.initialSetID,
        recoveredDraft: route.recoveredDraft,
        onBlocked: { draft in
          blockedSetShares.append(
            SetRefPickerRoute(
              conversationID: route.conversationID, initialSetID: route.initialSetID,
              recoveredDraft: draft))
        },
        onStaged: {
          setRefPickerRoute = nil
          conversationID = route.conversationID
        }
      )
    }
  }

  private var setRefEntryErrorPresented: Binding<Bool> {
    Binding(
      get: { setRefEntryErrorMessage != nil },
      set: { if !$0 { setRefEntryErrorMessage = nil } }
    )
  }

  private var videoRetryErrorPresented: Binding<Bool> {
    Binding(
      get: { videoViewModel.retryErrorMessage != nil },
      set: { if !$0 { videoViewModel.clearRetryError() } }
    )
  }

  private var readinessPrefill: ReadinessCheckin? {
    if case .done(let checkin) = readinessViewModel.gate { return checkin }
    return nil
  }

  private var showsSetRefEntry: Bool {
    guard let currentWorkout else { return false }
    return SetRefEntryVisibility.shouldShow(
      drafts: currentWorkout.drafts,
      isEditable: isEditable,
      hasActiveCoach: notifications?.activeCoach != nil,
      hasSharingContext: notifications?.chatContext?.setRefSharing != nil
    )
  }

  private func dismissExerciseNote() {
    noteVisit?.record("exit")
    noteVisit = nil
    workoutModalDidDismiss()
  }

  private func openExerciseNote(_ draft: TodayWorkoutSetRowDraft) {
    guard let day = currentDay else { return }
    noteVisit = viewModel.noteVisit(draft)
    noteVisit?.record("open")
    exerciseNote = ExerciseRefV1(
      exerciseName: draft.displayExerciseName,
      dayDate: day.date.formatted(.iso8601.year().month().day().dateSeparator(.dash)),
      planDayID: day.id,
      planExerciseID: !draft.isStudentAdded ? draft.planExerciseID : nil,
      exerciseID: draft.exerciseID)
  }

  private func openSetRefPicker() {
    guard !isPreparingSetRefPicker, let notifications else { return }
    isPreparingSetRefPicker = true
    setRefEntryErrorMessage = nil
    Task {
      let result = await notifications.openCoachConversation()
      isPreparingSetRefPicker = false
      guard case .opened(let openedConversationID) = result else {
        setRefEntryErrorMessage = StudentStrings.trainingShareConversationFailed
        return
      }
      let drafts = currentWorkout?.drafts ?? []
      let current = drafts.first { !$0.completed } ?? drafts.last
      setRefPickerRoute = SetRefPickerRoute(
        conversationID: openedConversationID,
        initialSetID: current.flatMap { $0.loggedSetID ?? $0.prescribed.id })
    }
  }

  private var safeHandoffBoundary: Bool {
    viewModel.skipSession.draft == nil && viewModel.warmupRoute == nil
      && !showsTargetEditor && !showingCycleOutlook
      && editing == nil && quickLogRoute == nil
      && directCameraTarget == nil
      && pendingDirectCameraTarget == nil && preparingVideoSetID == nil
      && weightEntry?.isPresented != true
      && viewModel.finishConfirmation == nil && !confirmationOnScreen
      && viewModel.completionPhase == nil && keypad?.current == nil
      && !videoViewModel.rowStates.values.contains { $0.attachment.status == .uploading }
  }

  private func workoutModalDidDismiss() { workoutModalIsPresented = false }

  private var hasRequestedWorkoutModal: Bool {
    viewModel.skipSession.draft != nil || showsTargetEditor || editing != nil
      || quickLogRoute != nil
      || visibleCompletion.wrappedValue != nil
      || showingCycleOutlook || showingReadinessSheet || setRefPickerRoute != nil
      || directCameraTarget != nil
      || exerciseNote != nil || replay.selected != nil || videoViewModel.missingAttachment != nil
  }

  private var restRingPresentationBlocked: Bool {
    if ancestorPresentationBlocked || bindFirstRun?.showsWelcome == true

    {
      return true
    }
    if viewModel.finishConfirmation != nil || confirmationOnScreen
      || viewModel.completionPhase == .celebration
    {
      return true
    }
    if hasRequestedWorkoutModal || workoutModalIsPresented || childPresentationBlocked
      || showingHistory || weightEntry?.isPresented == true
    {
      return true
    }
    if showingDirectCameraConsent || pendingDirectCameraTarget != nil
      || preparingVideoSetID != nil || exerciseNavigation?.reference != nil
    {
      return true
    }
    return isPreparingSetRefPicker || setRefEntryErrorMessage != nil
      || viewModel.actionErrorMessage != nil || videoViewModel.retryErrorMessage != nil
  }

  private func turnPlan(forward: Bool) {
    weekDates?.commit()
    guard safeHandoffBoundary else { return }
    Task {
      await viewModel.browseAdjacentPlan(forward: forward, isSafe: { safeHandoffBoundary })
      selectedDayID = viewModel.currentDay?.id
    }
  }

  private func enterTrainingIfSafe() async {
    guard safeHandoffBoundary else { return }
    await viewModel.enterTraining(isSafe: { safeHandoffBoundary })
    selectedDayID = viewModel.currentDay?.id
  }

  private func loadWorkout(
    for dayID: UUID?,
    preloadedPlan: StudentPlanView? = nil
  ) async {
    defer {
      if let dayID, selectedDayID == dayID, currentDay?.id != dayID,
        viewModel.unconfirmedSettledDays.contains(dayID)
      {
        selectedDayID = currentDay?.id
      }
    }
    if viewModel.isPreviewingPlan || viewModel.browsingPastPlan {
      await viewModel.loadBrowsingDay(dayID)
      return
    }
    let plan: StudentPlanView?
    if dayID == nil, preloadedPlan == nil {
      plan = try? await plans.fetchCurrentPlan(studentID: studentID)
    } else {
      plan = preloadedPlan
    }
    await viewModel.load(dayID: dayID, studentID: studentID, preloadedPlan: plan)
    if selectedDayID == nil || !viewModel.planDays.contains(where: { $0.id == selectedDayID }) {
      selectedDayID = currentDay?.id
    }
    await refreshWorkoutDetails()
  }

  private func refreshWorkoutDetails() async {
    if let currentDay, currentDay.id == selectedDayID {
      reviewCompleted = reviewStore.didCompleteReview(
        studentId: studentID,
        date: currentDay.scheduledDate
      )
    }
    await refreshReadinessStatus()
    guard let coachRPEReconciler,
      let reconciliation = await viewModel.reconcileCoachRPE(
        using: coachRPEReconciler,
        studentID: studentID
      ),
      reconciliation.didReconcile,
      currentDay?.id == selectedDayID, !viewModel.tracksDaySkip || safeHandoffBoundary
    else { return }
    await viewModel.load(dayID: selectedDayID, studentID: studentID)
  }

  private func refreshWorkoutPlan(fromChat: Bool = false) async {
    let tracksSkip = viewModel.tracksDaySkip
    if !tracksSkip {
      guard !fromChat else { return }
      viewModel.warmups?.retry()
      guard safeHandoffBoundary else {
        pendingNoticeRefresh = planNotices?.request != nil
        return
      }
    }
    await viewModel.refreshCurrentPlanIfAllowed(
      dayID: tracksSkip ? viewModel.currentDay?.id : selectedDayID,
      studentID: studentID, at: Date(), fromChat: fromChat, isSafe: { safeHandoffBoundary })
    if selectedDayID == nil || !viewModel.planDays.contains(where: { $0.id == selectedDayID }) {
      selectedDayID = currentDay?.id
    }
  }

  private func handedOffPlan(for dayID: UUID?) -> StudentPlanView? {
    guard let planHandoff, planHandoff.dayID == dayID
    else {
      return nil
    }
    return planHandoff.plan
  }

  private func handedOffWorkout(
    for dayID: UUID?
  ) -> (day: StudentPlanDay, drafts: [TodayWorkoutViewModel.SetRowDraft])? {
    guard let dayID, let plan = handedOffPlan(for: dayID),
      let day = plan.days.first(where: { $0.id == dayID })
    else {
      return nil
    }
    return (
      day,
      TodayWorkoutViewModel.makeDrafts(
        for: day,
        existingLogs: planHandoff?.existingLogs ?? []
      )
    )
  }

  private func refreshReadinessStatus() async {
    guard isEditable else { return }
    await readinessViewModel.load(studentId: studentID)
  }

  private func resolveInitialSelectionIfNeeded() {
    guard let initialDate, planHandoff == nil else { return }
    selectedDayID =
      viewModel.planDays.first {
        PlanCalendarDayIdentity.matches(
          planDate: $0.scheduledDate,
          selectedDate: initialDate,
          selectedCalendar: .current
        )
      }?.id ?? selectedDayID
  }
}

enum TodayWorkoutTitleResolver {
  static func title(
    day: StudentPlanDay?,
    days: [StudentPlanDay],
    planContext: TodayWorkoutPlanContext?,
    onboarding: OnboardingProfile?
  ) -> String {
    guard let day else { return StudentStrings.localized(.todayWorkoutView011) }
    let weekday = TrainingSequenceText.code(for: day, in: days)
    let family = day.exercises.lazy.compactMap {
      resolveCompetitionFamily(exercise: $0.exercise, onboarding: onboarding)
    }.first
    guard let lift = family?.studentDisplayName else { return weekday }
    return "\(weekday) · \(lift)"
  }

}

extension WeekDateEditing {
  @MainActor init(
    session: WeekDateSession, workout: TodayWorkoutViewModel,
    position: Binding<TrainingWeekPosition>, canSelect: @escaping () -> Bool
  ) {
    self.init(session: session) { date in
      var expected = position.wrappedValue
      workout.openDateCalendar(on: date, position: expected, allowSelection: canSelect()) { next in
        // Confirmation and a later rollback may only move the week we left on screen.
        guard position.wrappedValue == expected else { return }
        if workout.canBrowsePlan && canSelect() {
          expected.selectedDayID = next.selectedDayID
        }
        expected.monday = next.monday
        position.wrappedValue = expected
      }
    }
  }
}

@available(iOS 17.0, macOS 14.0, *)
private struct EditingTarget: Identifiable {
  let id: UUID
  let draft: TodayWorkoutViewModel.SetRowDraft
  let trainingDate: Date
  var dayID: UUID?
  let attachment: VideoAttachment?
}

@available(iOS 17.0, macOS 14.0, *)
private struct QuickLogRoute: Identifiable {
  let id = UUID()
  let day: StudentPlanDay
  let weekCode: String
  let plan: QuickLogPlan
}

private struct DirectCameraTarget: Identifiable {
  let id: UUID
  let trainingDate: Date
  let slot: VideoAttachment.SetSlot?
  let badge: VideoBadgeInfo
  let submission: VideoSubmission
}

private struct SetRefPickerRoute: Identifiable {
  var id: UUID { conversationID }

  let conversationID: UUID
  let initialSetID: UUID?
  var recoveredDraft: BlockedChatDraft?
}

enum SetRefEntryVisibility {
  static func shouldShow(
    drafts: [TodayWorkoutViewModel.SetRowDraft],
    isEditable: Bool,
    hasActiveCoach: Bool,
    hasSharingContext: Bool
  ) -> Bool {
    shouldShow(
      isEditable: isEditable,
      hasAvailableSet: drafts.contains {
        !$0.isExtra && !$0.isStudentAdded && $0.needsTrainingResult
      },
      hasActiveCoach: hasActiveCoach,
      hasSharingContext: hasSharingContext
    )
  }

  static func shouldShow(
    isEditable: Bool,
    hasAvailableSet: Bool,
    hasActiveCoach: Bool,
    hasSharingContext: Bool
  ) -> Bool {
    isEditable && hasAvailableSet && hasActiveCoach && hasSharingContext
  }
}
// swiftlint:enable file_length type_body_length

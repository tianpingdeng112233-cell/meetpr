// swiftlint:disable file_length
import Analytics
import ChatUI
import CoreModels
import DesignSystem
import Foundation
import RepositoryContracts
import SwiftUI

@available(iOS 17.0, macOS 14.0, *)
public struct StudentRootView: View {
  @Environment(StudentSetSyncSession.self) private var setSyncSession: StudentSetSyncSession?
  @Environment(SelfTrainStore.self) private var selfTrain: SelfTrainStore?
  @Environment(\.isStudentPresentationBlocked) private var ancestorPresentationBlocked
  @Environment(\.bindFirstRun) private var bindFirstRun
  @Environment(\.submitStudentAppFeedback) private var submitAppFeedback
  private let loginIdentifier: String
  private let profileCoach: ActiveCoachContext?
  @State private var injuryPromptPresented = false
  @State private var profileModel: MyProfileViewModel
  @State private var profileNavigation = ProfileNavigation()
  @State private var meetResults: MeetResultStore
  @State private var weightEntry: BodyWeightEntryModel
  @State private var finishConfirmation = FinishConfirmationPresentation()
  @Environment(PhoneAccount.self) private var phone: PhoneAccount?
  @Environment(UpdateNotesSession.self) private var updates: UpdateNotesSession?
  @State private var planNotices: PlanNoticeSession
  @State private var weekDates: WeekDateSession
  @State private var workoutKeypad = WorkoutKeypadSession()
  @State private var profileNavigationActive = false
  @State private var warmupActive = false
  @State private var warmupSync: WarmupSync
  private let invitation: StudentBindingInvitation?
  private let studentID: UUID
  private let plans: any StudentPlanRepository
  private let logs: any StudentTrainingLogRepository
  private let e1rm: any E1RMRepository
  private let readiness: any ReadinessRepository
  private let videoUploads: VideoUploadServices
  private let onboarding: any OnboardingRepository
  private let importedHistoryBackfill: ImportedHistoryBackfill
  private let onLogout: (@MainActor () async -> Void)?
  private let onWithdrawConsent: (@MainActor () async -> Void)?
  private let account: (any AccountRepository)?
  private let restTimerSettings: any StudentRestTimerSettingsStoring
  private let restTimerActivityController: any RestTimerActivityControlling
  @Binding private var pushRoute: PushRouteIntent?
  private var visiblePush: PushRouteIntent? {
    guard let selfTrain else { return pushRoute }
    return selfTrain.visibleRoute(pushRoute)
  }
  private var visibleFailure: UploadFailureDestination? {
    selfTrain?.coachVisible == false ? nil : PendingUploadFailure.shared.target
  }
  @State private var feedbackViewModel: FeedbackInboxViewModel
  @State private var evaluationSummaryViewModel: StudentEvaluationSummaryViewModel
  @State private var notifications: StudentNotificationsCoordinator?
  @State private var exerciseNavigation = ExerciseNoteNavigation()
  @State private var reportHidesTabBar = false
  @State private var calendarTabs = Set<StudentTab>()
  @State private var selectedTab = StudentTabShellPresentation.defaultTab
  @State private var trainingPlanRefreshTrigger = StudentTrainingPlanRefreshTrigger()
  @State private var trainingJumpToken = 0
  @State private var uploadFailureDestination: UploadFailureDestination?
  @State private var uploadFailureNavigationToken = 0
  @State private var workoutPlanHandoff: TodayWorkoutPlanHandoff?
  @State private var planRevision = 0
  @State private var planProjectionUpdate: StudentPlanView?
  @State private var pendingImportedHistoryReview: PendingImportedHistoryReview?
  @State private var importedHistoryReviewQueue: [PendingImportedHistoryReview] = []
  @State private var importedHistoryRefreshToken = 0
  @State private var tabHostStore = StudentTabHostStore()
  @Environment(\.scenePhase) private var scenePhase

  public init() {
    let plan = StudentDemoSeed.makePlanView()
    let store = StudentRootDemoPlanStore(studentID: StudentDemoSeed.studentID, plan: plan)
    let logs = InMemoryStudentTrainingLogRepository(
      seed: StudentDemoSeed.makeHistoricalLogs(studentID: StudentDemoSeed.studentID),
      added: StudentDemoSeed.makeStudentAddedLogs(plan: plan)
    )
    self.init(
      studentID: StudentDemoSeed.studentID,
      plans: InMemoryStudentPlanRepository(store: store),
      logs: logs,
      feedback: InMemoryStudentFeedbackRepository(
        seed: StudentDemoSeed.makeFeedback(studentID: StudentDemoSeed.studentID)
      ),
      e1rm: InMemoryE1RMRepository(
        seedPoints: StudentDemoSeed.makeE1RMHistory(studentID: StudentDemoSeed.studentID),
        seedPRs: StudentDemoSeed.makeUnacknowledgedPR(studentID: StudentDemoSeed.studentID)
      ),
      readiness: InMemoryReadinessRepository(
        seed: StudentDemoSeed.makeReadinessHistory(studentID: StudentDemoSeed.studentID)
      ),
      importedHistoryReviews: InMemoryImportedHistoryReviewStore()
    )
  }

  // swiftlint:disable:next function_body_length
  public init(
    studentID: UUID = StudentDemoSeed.studentID,
    loginIdentifier: String = "",
    plans: any StudentPlanRepository,
    logs: any StudentTrainingLogRepository,
    feedback: any StudentFeedbackRepository,
    // Optional-with-nil (not `= InMemoryVideoMarkerRepository()`): a public
    // default argument is emitted into the CALLER, and app-level targets that
    // don't link RepositoryContracts directly would fail to link the symbol.
    videoMarkers: (any VideoMarkerRepository)? = nil,
    e1rm: any E1RMRepository = LocalE1RMRepository(),
    readiness: any ReadinessRepository = InMemoryReadinessRepository(),
    videoUploads: VideoUploadServices? = nil,
    onboarding: (any OnboardingRepository)? = nil,
    evaluationSummaries: (any EvaluationSummaryRepository)? = nil,
    summaryReadStore: (any EvaluationSummaryReadStoring)? = nil,
    onLogout: (@MainActor () async -> Void)? = nil,
    onWithdrawConsent: (@MainActor () async -> Void)? = nil,
    account: (any AccountRepository)? = nil,
    importedHistoryReviews: (any ImportedHistoryReviewStoring)? = nil,
    restTimerSettings: any StudentRestTimerSettingsStoring =
      UserDefaultsRestTimerSettingsStore(),
    restTimerActivityController: any RestTimerActivityControlling =
      NoOpRestTimerActivityController(),
    invitation: StudentBindingInvitation? = nil,
    allowsChat: Bool = false,
    chat: (any ChatRepository)? = nil,
    currentUserID: UUID? = nil,
    inbox: ChatInboxViewModel? = nil,
    sendCoordinator: ChatSendCoordinator? = nil,
    activeCoach: ActiveCoachContext? = nil,
    onBindingInvalidated: @escaping @Sendable () async -> Void = {},
    pushRoute: Binding<PushRouteIntent?> = .constant(nil)
  ) {
    self.invitation = invitation
    self.loginIdentifier = loginIdentifier
    self.profileCoach = activeCoach
    self.studentID = studentID
    self.plans = plans
    _warmupSync = State(initialValue: WarmupSync(studentID: studentID, plans: plans))
    let demo = plans is InMemoryStudentPlanRepository ? PlanNoticeDemo.selected : nil
    _planNotices = State(initialValue: PlanNoticeSession(demo: demo))
    _weekDates = State(initialValue: WeekDateSession(studentID: studentID, plans: plans))
    self.logs = logs
    self.e1rm = e1rm
    self.readiness = readiness
    let resolvedVideoUploads = videoUploads ?? .demo()
    self.videoUploads = resolvedVideoUploads
    self.onLogout = onLogout
    self.onWithdrawConsent = onWithdrawConsent
    self.account = account
    self.restTimerSettings = restTimerSettings
    self.restTimerActivityController = restTimerActivityController
    self._pushRoute = pushRoute
    let resolvedOnboarding =
      onboarding
      ?? InMemoryOnboardingRepository(
        studentId: studentID,
        seed: StudentDemoSeed.makeOnboardingProfile(studentID: studentID),
        seedRecentBodyWeights: true
      )
    self.onboarding = resolvedOnboarding
    self._profileModel = State(
      initialValue: MyProfileViewModel(studentId: studentID, repo: resolvedOnboarding))
    self._meetResults = State(
      initialValue: MeetResultStore(studentID: studentID, onboarding: resolvedOnboarding))
    self._weightEntry = State(
      initialValue: BodyWeightEntryModel(studentID: studentID, onboarding: resolvedOnboarding))
    let resolvedImportedHistoryReviews: any ImportedHistoryReviewStoring
    if let importedHistoryReviews {
      resolvedImportedHistoryReviews = importedHistoryReviews
    } else if plans is InMemoryStudentPlanRepository {
      resolvedImportedHistoryReviews = InMemoryImportedHistoryReviewStore()
    } else {
      resolvedImportedHistoryReviews = LocalImportedHistoryReviewStore()
    }
    self.importedHistoryBackfill = ImportedHistoryBackfill(
      logs: logs,
      onboarding: resolvedOnboarding,
      plans: plans,
      catalogReader: plans as? any ExerciseCatalogReading,
      e1rm: e1rm,
      reviews: resolvedImportedHistoryReviews
    )
    let feedbackViewModel = FeedbackInboxViewModel(
      repository: feedback,
      markerRepository: videoMarkers ?? InMemoryVideoMarkerRepository()
    )
    let evaluationSummaryViewModel = StudentEvaluationSummaryViewModel(
      summaries: evaluationSummaries ?? InMemoryEvaluationSummaryRepository(),
      plans: plans,
      readStore: summaryReadStore ?? UserDefaultsEvaluationSummaryReadStore()
    )
    self._feedbackViewModel = State(initialValue: feedbackViewModel)
    self._evaluationSummaryViewModel = State(initialValue: evaluationSummaryViewModel)

    let chatContext: StudentChatContext?
    if allowsChat,
      let chat,
      let currentUserID,
      let inbox,
      let sendCoordinator
    {
      chatContext = StudentChatContext(
        repository: chat,
        currentUserID: currentUserID,
        inbox: inbox,
        sendCoordinator: sendCoordinator,
        setRefSharing: TodaySetRefSharingSource(
          studentID: studentID,
          plans: plans,
          logs: logs,
          videoManager: resolvedVideoUploads.manager, replay: resolvedVideoUploads.replayRepository
        ).sharingContext()
      )
    } else {
      chatContext = nil
    }

    if allowsChat {
      self._notifications = State(
        initialValue: StudentNotificationsCoordinator(
          plans: plans,
          feedback: feedbackViewModel,
          evaluation: evaluationSummaryViewModel,
          activeCoach: activeCoach,
          chatContext: chatContext,
          onBindingInvalidated: onBindingInvalidated
        )
      )
    } else {
      self._notifications = State(initialValue: nil)
    }
  }
}

extension StudentRootView {
  private var unboundPhoneOpportunity: Bool {
    invitation != nil && selectedTab == .training && scenePhase == .active
      && !ancestorPresentationBlocked && selfTrain?.coachVisible != false
      && !injuryPromptPresented && pendingImportedHistoryReview == nil
      && !weightEntry.isPresented && meetResults.entry == nil && !profileNavigationActive
      && updates?.phoneReady == true
  }

  private var showsUpdates: Bool {
    selectedTab == .training && invitation == nil && selfTrain?.coachVisible != false
      && updates?.isPresented == true
  }

  public var body: some View {
    studentTabs
      .overlay(alignment: .bottom) {
        if selectedTab != .training, weekDates.notice != nil {
          WeekDateToast(session: weekDates, dockTop: nil, ringVisible: false)
            .padding(.bottom, MeetPRSpacing.point64)
            .allowsHitTesting(false)
        }
      }
      .allowsHitTesting(
        planNotices.presented == nil && weekDates.calendar == nil && !showsUpdates
      )
      .accessibilityHidden(
        showsUpdates || planNotices.presented != nil || weekDates.calendar != nil
      )
      .sensoryFeedback(.impact(weight: .light), trigger: weekDates.calendar != nil) { _, open in
        open
      }
      .overlay {
        if let calendar = weekDates.calendar {
          WeekDateCalendarView(calendar: calendar, session: weekDates)
        } else if let notice = planNotices.presented {
          PlanNoticeView(
            copy: PlanNoticeText(notice, coach: planNotices.request?.coachDisplayName),
            close: { planNotices.dismiss() }, accept: planNotices.accept)
        } else if let updates, showsUpdates {
          UpdateNotesCard(pages: updates.pages) {
            Task { await updates.acknowledge() }
          }
        }
      }
      .modifier(FinishConfirmationHost(presentation: finishConfirmation))
      .task {
        if invitation == nil { warmupSync.start(network: UploadNetworkMonitor()) }
      }
      .onChange(of: unboundPhoneOpportunity, initial: true) { _, eligible in
        updates?.considerPhone(eligible: eligible, account: phone)
      }
      .onChange(of: invitation != nil, initial: true) { _, unbound in
        if unbound { updates?.dismiss() }
      }
      .onDisappear { warmupSync.stop() }
      .task(id: profileCoach?.coachID) {
        weekDates.connect(notifications)
        await weekDates.flush()
      }
      .modifier(
        InjuryPromptHost(
          model: profileModel, presented: $injuryPromptPresented,
          blocked: ancestorPresentationBlocked || pendingImportedHistoryReview != nil
            || weightEntry.isPresented || meetResults.entry != nil || profileNavigationActive)
      )
      .modifier(MeetResultHost(store: meetResults, finish: { selectedTab = .growth }))
      .task(id: selectedTab) {
        if selectedTab == .training || selectedTab == .growth { await meetResults.load() }
      }
      .task(id: meetResults.revision) {
        if meetResults.revision > 0 {
          async let refresh: Void = meetResults.load()
          await weightEntry.load()
          await refresh
        }
      }
      .onChange(of: scenePhase) { _, phase in
        if phase == .active {
          warmupSync.retry()
          Task { await meetResults.load() }
        }
      }
  }

}

extension StudentRootView {
  private var studentTabs: some View {
    let shell = StudentTabShellPresentation(
      selection: selectedTab, allowsCoach: invitation != nil || notifications != nil)
    return ZStack {
      if let invitation {
        UnboundTabPreview(tab: .coach, invitation: invitation)
          .studentTabLayer(shell.layer(for: .coach), store: tabHostStore)
        UnboundTabPreview(tab: .training, invitation: invitation)
          .studentTabLayer(shell.layer(for: .training), store: tabHostStore)
      } else {
        if let notifications {
          StudentCoachTab(
            studentID: studentID, coordinator: notifications,
            isVisible: selectedTab == .coach && !ancestorPresentationBlocked
              && pendingImportedHistoryReview == nil && !injuryPromptPresented
              && !weightEntry.isPresented,
            onOpenTraining: openPlanNotification
          )
          .studentTabLayer(shell.layer(for: .coach), store: tabHostStore)
        }

        TodayWorkoutView(
          studentID: studentID, isVisible: selectedTab == .training,
          setSyncQueue: setSyncSession?.queue, plans: plans, logs: logs, e1rm: e1rm,
          onboarding: onboarding, readiness: readiness,
          restTimerSettings: restTimerSettings,
          restTimerActivityController: restTimerActivityController,
          videoUploads: videoUploads,
          feedbackViewModel: feedbackViewModel,
          planHandoff: workoutPlanHandoff,
          jumpToTodayToken: trainingJumpToken,
          uploadFailureDestination: uploadFailureDestination,
          uploadFailureNavigationToken: uploadFailureNavigationToken,
          planRevision: planRevision,
          planProjectionUpdate: planProjectionUpdate,
          planRefreshRevision: trainingPlanRefreshTrigger.revision,
          chatRefreshRevision: trainingPlanRefreshTrigger.chatRevision,
          notifications: notifications,
          onOpenPlanNotification: openPlanNotification,
          onPlanChanged: propagatePlanProjection,
          onWarmupVisibility: { warmupActive = $0 },
          onOpenCoach: { if notifications != nil { selectedTab = .coach } }
        )
        .environment(selfTrain)
        .environment(warmupSync)
        .environment(weekDates)
        .environment(updates)
        .environment(\.submitStudentAppFeedback, submitAppFeedback)
        .environment(planNotices)
        .environment(finishConfirmation)
        .environment(workoutKeypad)
        .environment(meetResults)
        .environment(weightEntry)
        .environment(profileNavigation)
        // Each tab owns a UIHostingController; explicitly carry ancestor state across that boundary.
        .environment(\.bindFirstRun, bindFirstRun)
        .environment(
          \.isStudentPresentationBlocked,
          ancestorPresentationBlocked || pendingImportedHistoryReview != nil
            || !importedHistoryReviewQueue.isEmpty || injuryPromptPresented
        )
        .studentTabLayer(shell.layer(for: .training), store: tabHostStore)

      }

      TrainingHistoryView(
        invitation: invitation, showsConversion: invitation != nil || profileCoach != nil,
        studentID: studentID, plans: plans, logs: logs, e1rm: e1rm,
        onboarding: onboarding,
        feedbackViewModel: invitation == nil ? feedbackViewModel : nil,
        videoUploads: videoUploads,
        importedHistoryRefreshToken: importedHistoryRefreshToken,
        onImportedHistoryRefresh: { await runImportedHistoryBackfill() },
        notifications: notifications,
        onOpenPlanNotification: openPlanNotification,
        onOpenTraining: { selectedTab = .training }
      )
      .environment(meetResults)
      .environment(weightEntry)
      .studentTabLayer(shell.layer(for: .growth), store: tabHostStore)

      MyProfileView(
        invitation: invitation,
        studentID: studentID, loginIdentifier: loginIdentifier, activeCoach: profileCoach,
        onNavigationChanged: { profileNavigationActive = $0 },
        plans: plans,
        e1rm: e1rm,
        onboarding: onboarding,
        profileModel: profileModel,
        readiness: readiness,
        onLogout: onLogout.map { action in
          { @MainActor in
            await weekDates.flush()
            // A gated logout can still be cancelled by either queue.
            if selfTrain == nil { await TrainingReminderServices.live.scheduler.clear() }
            await action()
          }
        },
        onWithdrawConsent: onWithdrawConsent,
        account: account,
        logs: logs,
        restTimerSettings: restTimerSettings,
        notifications: notifications,
        onOpenPlanNotification: openPlanNotification
      )
      .environment(\.submitStudentAppFeedback, submitAppFeedback)
      .environment(setSyncSession)
      .environment(phone)
      .environment(selfTrain)
      .environment(meetResults)
      .environment(profileNavigation)
      .studentTabLayer(shell.layer(for: .profile), store: tabHostStore)

    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    // The hosted tab stops at the safe area. Without the tab bar, the window shows below it.
    .background {
      if selectedTab == .training, warmupActive { Color.MeetPR.bgBase.ignoresSafeArea() }
    }
    .buttonStyle(PressScaleButtonStyle())
    .onPreferenceChange(CalendarTabBarHiddenKey.self) { calendarTabs = $0 }
    .onPreferenceChange(ReportTabBarHiddenKey.self) { reportHidesTabBar = $0 }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if !calendarTabs.contains(selectedTab) && !(selectedTab == .coach && reportHidesTabBar)
        && (selectedTab != .profile || !profileNavigationActive)
        && (selectedTab != .training || !warmupActive)
      {
        MeetPRTabBar(
          selection: Binding(
            get: { selectedTab },
            set: { tab in
              if tab == .training { trainingJumpToken += 1 }
              selectedTab = tab
            }
          ),
          items: shell.tabs.map { tab in
            switch tab {
            case .training:
              MeetPRTabBarItem(
                id: tab, title: StudentStrings.localized(.studentRootView002), icon: .training)
            case .coach:
              MeetPRTabBarItem(
                id: tab, title: StudentStrings.localized(.coachTabTitle), icon: .message,
                badge: selectedTab == .coach ? 0 : notifications?.totalUnreadCount ?? 0)
            case .growth:
              MeetPRTabBarItem(
                id: tab, title: StudentStrings.localized(.studentRootView003), icon: .growth)
            case .profile:
              MeetPRTabBarItem(
                id: tab, title: StudentStrings.localized(.studentRootView004), icon: .profile)
            }
          },
          selectedColor: Color.MeetPR.goldText,
          iconSize: 20, selectedWeight: .semibold, badgeFontSize: 10,
          badgeBorder: Color.MeetPR.surfaceCard
        )
      }
    }
    .accessibilityHidden(
      (workoutKeypad.current != nil && !workoutKeypad.allowsBackgroundInteraction)
        || weightEntry.isPresented
    )
    .overlay(alignment: .bottom) {
      WorkoutKeypadOverlay(session: workoutKeypad)
      BodyWeightEntryOverlay(model: weightEntry)
    }
    .onChange(of: profileNavigation.destination) { _, destination in
      if destination != nil { selectedTab = .profile }
    }
    .onReceive(BodyWeightChanges.publisher) { notification in
      if notification.object as? UUID == studentID { Task { await weightEntry.load() } }
    }
    .environment(exerciseNavigation)
    .onChange(of: exerciseNavigation.reference) { _, reference in
      if reference != nil { selectedTab = .training }
    }
    .onChange(of: selectedTab) { _, tab in
      workoutKeypad.cancel()
      if tab != .training {
        updates?.dismiss()
        weekDates.commit()
      }
    }
    .task {
      await weightEntry.load()
      guard invitation == nil else { return }
      handlePushRoute(visiblePush)
      await TrainingReminderBootstrap.reconcile(
        studentID: studentID,
        services: .live
      )
      if let notifications {
        await notifications.loadIfNeeded(studentID: studentID)
        if scenePhase == .active {
          notifications.startChatPolling()
        }
      } else {
        if feedbackViewModel.state == .idle {
          await feedbackViewModel.load(studentID: studentID)
        }
        await evaluationSummaryViewModel.load(studentID: studentID)
      }
      await runImportedHistoryBackfill()
    }
    .onChange(of: visibleFailure, initial: true) {
      guard visibleFailure != nil, invitation == nil,
        let destination = PendingUploadFailure.shared.consume(for: studentID)
      else {
        return
      }
      uploadFailureDestination = destination
      uploadFailureNavigationToken += 1
      selectedTab = .training
    }
    .onChange(of: selectedTab, initial: true) { oldTab, newTab in
      guard invitation == nil else { return }
      if oldTab != newTab {
        if selfTrain?.coachVisible == true { selfTrain?.cancelChatPush() }
        trainingPlanRefreshTrigger.handleTabSelection(newTab)
      }
      switch newTab {
      case .coach:
        break
      case .training:
        if oldTab != newTab { Task { await weightEntry.load() } }
        Analytics.shared.screen(.todayWorkout)
      case .growth:
        Analytics.shared.screen(.progressHistory)
        Task { await runImportedHistoryBackfill() }
      case .profile:
        Analytics.shared.screen(.account)
      }
    }
    .onChange(of: visiblePush) { _, route in
      handlePushRoute(route)
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .background { weekDates.enteredBackground() }
      trainingPlanRefreshTrigger.handleScenePhase(phase)
      guard let notifications else { return }
      if phase == .active {
        notifications.startChatPolling()
        Task { await notifications.reload(studentID: studentID) }
      } else {
        notifications.stopChatPolling()
      }
    }
    .onDisappear {
      notifications?.stopChatPolling()
    }
    .importedHistoryReviewAlert(
      review: $pendingImportedHistoryReview,
      onAnswer: answerImportedHistoryReview
    )
  }

  var hasNotificationCoordinator: Bool {
    notifications != nil
  }

  private func openPlanNotification() {
    Task {
      let plan: StudentPlanView?
      do {
        plan = try await plans.refreshCurrentPlan(studentID: studentID)
      } catch {
        plan = try? await plans.fetchCurrentPlan(studentID: studentID)
      }
      forcePlanTreeReload()
      workoutPlanHandoff = plan.flatMap { plan in
        let sequence = StudentPlanSequence(days: plan.days)
        guard let day = sequence.cursorDay ?? sequence.orderedDays.last else { return nil }
        return TodayWorkoutPlanHandoff(plan: plan, dayID: day.id, existingLogs: [])
      }
      trainingJumpToken += 1
      selectedTab = StudentNotificationRoute.plan.targetTab(from: selectedTab)
    }
  }

  private func forcePlanTreeReload() {
    planProjectionUpdate = nil
    workoutPlanHandoff = nil
    planRevision += 1
  }

  private func propagatePlanProjection(_ plan: StudentPlanView) {
    planProjectionUpdate = plan
  }

  private func handlePushRoute(_ route: PushRouteIntent?) {
    guard invitation == nil, let route else { return }
    switch route {
    case .chatMessage:
      trainingPlanRefreshTrigger.handlePushRoute(route)
      pushRoute = nil
      if notifications != nil { selectedTab = .coach }
    case .planShifted(let routeStudentID, _), .planShiftUndone(let routeStudentID, _),
      .planUpdated(let routeStudentID, _), .planPublished(let routeStudentID, _):
      pushRoute = nil
      guard routeStudentID == studentID,
        StudentNotificationRoute.route(for: route) == .plan
      else { return }
      if selectedTab == .training {
        trainingPlanRefreshTrigger.handlePushRoute(route)
      }
      openPlanNotification()
    case .missedTraining, .prCongrats, .videoPending, .bindRequest, .bindAccepted, .planShift:
      pushRoute = nil
    }
  }

  @MainActor
  private func runImportedHistoryBackfill() async {
    guard let result = try? await importedHistoryBackfill.backfill(studentID: studentID) else {
      return
    }
    importedHistoryReviewQueue = ImportedHistoryReviewQueue.appendingUnique(
      result.pendingReviews,
      current: pendingImportedHistoryReview,
      waiting: importedHistoryReviewQueue
    )
    presentNextImportedHistoryReview()
    if result.newImportedPointCount > 0 {
      importedHistoryRefreshToken += 1
    }
  }

  @MainActor
  private func answerImportedHistoryReview(
    _ review: PendingImportedHistoryReview,
    decision: ImportedHistoryReviewDecision
  ) async {
    try? await importedHistoryBackfill.answer(review, decision: decision)
    importedHistoryReviewQueue.removeAll { $0.id == review.id }
    if pendingImportedHistoryReview?.id == review.id {
      pendingImportedHistoryReview = nil
    }
    presentNextImportedHistoryReview()
    importedHistoryRefreshToken += 1
  }

  private func presentNextImportedHistoryReview() {
    guard pendingImportedHistoryReview == nil else { return }
    let next = ImportedHistoryReviewQueue.takingNext(from: importedHistoryReviewQueue)
    pendingImportedHistoryReview = next.current
    importedHistoryReviewQueue = next.waiting
  }
}

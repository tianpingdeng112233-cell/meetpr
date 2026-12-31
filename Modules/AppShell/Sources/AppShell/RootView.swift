import Analytics
import ChatUI
import CoachKit
import CoreModels
import DesignSystem
import Foundation
import Networking
import RepositoryContracts
import StudentKit
import SwiftUI

@available(iOS 17.0, macOS 14.0, *)
public struct RootView: View {
  @Environment(Session.self) private var session
  @Environment(\.scenePhase) private var scenePhase
  private let coachPlans: any PlanRepository
  private let coachInviteCodes: any InviteCodeRepository
  private let coachBindQueue: any CoachBindQueueRepository
  private let coachEvaluations: any EvaluationRepository
  private let coachEvaluationSummaries: any EvaluationSummaryRepository
  private let coachStudentProfiles: any OnboardingProfileReading
  private let studentPlans: any StudentPlanRepository
  private let studentLogs: any StudentTrainingLogRepository
  private let studentFeedback: any StudentFeedbackRepository
  private let videoMarkers: any VideoMarkerRepository
  private let studentE1RM: any E1RMRepository
  private let studentReadiness: any ReadinessRepository
  private let studentVideoUploads: VideoUploadServices?
  private let selfTrainSeed: SelfTrainSeed?
  private let restTimerActivityController: any RestTimerActivityControlling
  private let studentBind: any BindRepository
  private let studentOnboarding: any OnboardingRepository
  private let studentEvaluations: any EvaluationRepository
  private let studentEvaluationSummaries: any EvaluationSummaryRepository
  private let studentAccount: any AccountRepository
  private let summaryReadStore: any EvaluationSummaryReadStoring
  private let pendingBindStore: any PendingBindCodeStoring
  private let onboardingDraftStore = LocalOnboardingDraftStore()
  private let coachStudentVideos: any CoachStudentVideoRepository
  private let coachVideoQueue: (any CoachVideoQueueRepository)?
  private let coachExerciseStats: any CoachExerciseStatsProviding
  private let draftStore: DraftStore
  private let analyticsMode: AnalyticsMode
  let pushRegistrar: PushRegistrar?
  @State var coachInvitation = false
  @State private var chatSession: ChatSessionController
  private let chatRepository: (any ChatRepository)?
  public init(
    coachPlans: any PlanRepository = InMemoryPlanRepository.preview(),
    coachInviteCodes: (any InviteCodeRepository)? = nil,
    coachBindQueue: (any CoachBindQueueRepository)? = nil,
    coachEvaluations: (any EvaluationRepository)? = nil,
    coachEvaluationSummaries: (any EvaluationSummaryRepository)? = nil,
    coachStudentProfiles: (any OnboardingProfileReading)? = nil,
    studentPlans: (any StudentPlanRepository)? = nil,
    studentLogs: (any StudentTrainingLogRepository)? = nil,
    studentFeedback: (any StudentFeedbackRepository)? = nil,
    videoMarkers: (any VideoMarkerRepository)? = nil,
    studentE1RM: (any E1RMRepository)? = nil,
    studentReadiness: (any ReadinessRepository)? = nil,
    studentVideoUploads: VideoUploadServices? = nil,
    selfTrainSeed: SelfTrainSeed? = nil,
    restTimerActivityController: (any RestTimerActivityControlling)? = nil,
    studentBind: (any BindRepository)? = nil,
    studentOnboarding: (any OnboardingRepository)? = nil,
    studentEvaluations: (any EvaluationRepository)? = nil,
    studentEvaluationSummaries: (any EvaluationSummaryRepository)? = nil,
    studentAccount: (any AccountRepository)? = nil,
    summaryReadStore: (any EvaluationSummaryReadStoring)? = nil,
    pendingBindStore: any PendingBindCodeStoring = UserDefaultsPendingBindCodeStore(),
    coachStudentVideos: (any CoachStudentVideoRepository)? = nil,
    coachVideoQueue: (any CoachVideoQueueRepository)? = nil,
    exerciseStats: (any CoachExerciseStatsProviding)? = nil,
    chatSession: ChatSessionController = ChatSessionController(),
    chatRepository: (any ChatRepository)? = nil,
    draftStore: DraftStore = DraftStore.shared,
    analyticsMode: AnalyticsMode = .disabled,
    pushRegistrar: PushRegistrar? = nil
  ) {
    self.coachPlans = coachPlans
    self.coachInviteCodes = coachInviteCodes ?? RootViewDemoDefaults.inviteCodes()
    self.studentPlans = studentPlans ?? RootViewDemoDefaults.plans()
    self.studentLogs = studentLogs ?? RootViewDemoDefaults.logs()
    self.studentFeedback = studentFeedback ?? RootViewDemoDefaults.feedback()
    self.videoMarkers = videoMarkers ?? InMemoryVideoMarkerRepository()
    self.studentE1RM = studentE1RM ?? RootViewDemoDefaults.e1rm()
    self.studentReadiness = studentReadiness ?? RootViewDemoDefaults.readiness()
    self.studentVideoUploads = studentVideoUploads
    self.selfTrainSeed = selfTrainSeed
    self.restTimerActivityController =
      restTimerActivityController ?? NoOpRestTimerActivityController()
    self.studentBind = studentBind ?? RootViewDemoDefaults.bind()
    self.studentOnboarding = studentOnboarding ?? RootViewDemoDefaults.onboarding()
    self.coachBindQueue =
      coachBindQueue
      ?? InMemoryCoachBindQueueRepository(coachId: StudentDemoSeed.coachID)
    self.coachEvaluations = coachEvaluations ?? InMemoryCoachEvaluationRepository()
    self.coachEvaluationSummaries =
      coachEvaluationSummaries
      ?? InMemoryCoachEvaluationSummaryRepository(coachId: StudentDemoSeed.coachID)
    self.coachStudentProfiles =
      coachStudentProfiles ?? RootViewDemoDefaults.coachStudentProfiles()
    self.studentEvaluations = studentEvaluations ?? InMemoryStudentEvaluationRepository()
    self.studentEvaluationSummaries =
      studentEvaluationSummaries ?? InMemoryEvaluationSummaryRepository()
    self.studentAccount = studentAccount ?? InMemoryAccountRepository()
    self.summaryReadStore = summaryReadStore ?? UserDefaultsEvaluationSummaryReadStore()
    self.pendingBindStore = pendingBindStore
    self.coachStudentVideos = coachStudentVideos ?? InMemoryCoachStudentVideoRepository()
    self.coachVideoQueue = coachVideoQueue
    self.coachExerciseStats = exerciseStats ?? RootViewDemoDefaults.exerciseStats()
    _chatSession = State(initialValue: chatSession)
    self.chatRepository = chatRepository
    self.draftStore = draftStore
    self.analyticsMode = analyticsMode
    self.pushRegistrar = pushRegistrar
    Analytics.shared.prepare(mode: analyticsMode)
  }
  public var body: some View {
    routedContent
      .task { await session.phoneFeature.load(session.auth) }
      .studentAppFeedback(session: session)
      .onOpenURL(perform: receiveInvitation)
      .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
        if let url = activity.webpageURL { receiveInvitation(url) }
      }
      .buttonStyle(PressScaleButtonStyle())
      .analyticsFrictionFeedbackPrompt()
      .modifier(AnalyticsRootModifier(session: session, mode: analyticsMode))
      .onChange(of: scenePhase) { _, phase in
        switch phase {
        case .active:
          chatSession.noteScenePhase(isActive: true)
          pushRegistrar?.applicationDidBecomeActive()
          if case .authenticated(let user) = session.state, user.role == .coachedStudent {
            Task { await studentVideoUploads?.manager.resumeInForeground(studentID: user.id) }
          }
        case .background:
          chatSession.noteScenePhase(isActive: false)
        case .inactive: break
        @unknown default: break
        }
      }
      .onChange(of: session.state) { oldState, newState in
        guard case .authenticated(let previous) = oldState else { return }
        if case .authenticated(let current) = newState, current.id == previous.id { return }
        coachInvitation = false
        resetPushSession(for: newState)
      }
  }
  @ViewBuilder
  private var routedContent: some View {
    switch session.state {
    case .anonymous:
      AuthFlowView(showsSuspensionNotice: Bindable(session).showsSuspensionNotice)
    case .authenticating:
      // Cold start covers this with the launch splash (spec 099); logout shows it bare.
      ProgressView().launchBlocking()
    case .authenticated(let user):
      authenticatedContent(for: user)
    }
  }
  @ViewBuilder
  private func authenticatedContent(for user: User) -> some View {
    Group {
      switch Self.authenticatedDestination(for: user.role) {
      case .login:
        AuthFlowView()
      case .coach:
        coachRoot(for: user)
      case .studentBehindE1RMGate:
        studentEntry(for: user)
      }
    }
    .onAppear { registerForPushIfAllowed(role: user.role) }
  }
  @ViewBuilder
  private func studentEntry(for user: User) -> some View {
    SelfTrainGate(
      user: user, session: session, plans: studentPlans, logs: studentLogs,
      onboarding: studentOnboarding, account: studentAccount,
      withdraw: { await session.withdrawPrivacyConsent() },
      controller: restTimerActivityController, demo: analyticsMode == .disabled,
      seed: selfTrainSeed, videos: studentVideoUploads, chat: chatRepository,
      invitation: $coachInvitation, push: pushRegistrar, onLogout: { await session.logout() },
      coached: { requestLogout in
        if user.role == .coachedStudent {
          bindGatedStudentRoot(for: user, onLogout: requestLogout)
        } else {
          trainingServices(for: user, onLogout: requestLogout) { logout in
            studentRoot(for: user, activeCoach: nil, chat: nil, allowsChat: false, onLogout: logout)
          }
        }
      }
    )
    .modifier(PhoneAccountHost(user: user))
    .id(user.id)
  }
  private func trainingServices<Content: View>(
    for user: User, onLogout: @escaping @MainActor () async -> Void,
    @ViewBuilder content: @escaping (@escaping @MainActor () async -> Void) -> Content
  ) -> some View {
    StudentSetSyncHost(
      studentID: user.id, plans: studentPlans, logs: studentLogs,
      videos: studentVideoUploads, onLogout: onLogout,
      content: { logout in
        E1RMCompetitionLiftGate(
          studentID: user.id, plans: studentPlans, logs: studentLogs,
          onboarding: studentOnboarding, e1rm: studentE1RM
        ) { content(logout) }
      }
    )
  }
  @ViewBuilder
  private func coachRoot(for user: User) -> some View {
    if let chatRepository {
      // The coach root must never inherit a student-bound coach context.
      if let chat = chatSession.context, chat.currentUserID == user.id,
        chatSession.activeStudentCoachID == nil
      {
        coachContent(for: user, chat: chat)
      } else {
        ProgressView()
          .launchBlocking()
          .task(id: user.id) {
            await chatSession.activateCoach(
              repository: chatRepository,
              currentUserID: user.id
            )
          }
      }
    } else {
      coachContent(for: user, chat: nil)
    }
  }

  private func coachContent(for user: User, chat: ChatSessionContext?) -> some View {
    CoachRootView(
      repository: coachPlans,
      studentPlans: studentPlans,
      studentLogs: studentLogs,
      feedback: studentFeedback,
      videoMarkers: videoMarkers,
      inviteCodes: coachInviteCodes,
      studentVideos: coachStudentVideos,
      readiness: studentReadiness,
      exerciseStats: coachExerciseStats,
      bindQueue: coachBindQueue,
      evaluations: coachEvaluations,
      evaluationSummaries: coachEvaluationSummaries,
      studentProfiles: coachStudentProfiles,
      videoQueue: coachVideoQueue,
      chat: chat?.repository,
      currentUserID: chat?.currentUserID,
      inbox: chat?.inbox,
      sendCoordinator: chat?.sendCoordinator,
      coachDisplayName: user.name,
      privacyPolicyURL: AnalyticsPrivacyNotice.privacyPolicyURL,
      onLogout: { await session.logout() },
      draftStore: draftStore,
      pushRoute: pushRouteBinding
    )
  }
}

extension RootView {
  // swiftlint:disable:next function_body_length
  private func bindGatedStudentRoot(
    for user: User, onLogout: @escaping @MainActor () async -> Void
  ) -> some View {
    let onboarding = studentOnboarding
    let studentId = user.id
    return BindGateView(
      studentId: studentId, bind: studentBind, stash: pendingBindStore,
      evaluations: studentEvaluations,
      notificationPermission: studentNotificationPermissionActions,
      bindingRefreshRevision: pushRegistrar?.bindingRefreshRevision ?? 0,
      hasCachedTraining: {
        await StudentPlanCache().loadPlan(studentID: studentId) != nil
      },
      isOnboardingComplete: {
        (try? await onboarding.fetchProfile(studentId: studentId))?.isCompleted == true
      },
      onboardingProfile: {
        try? await onboarding.fetchProfile(studentId: studentId)
      },
      onLogout: onLogout,
      willApplyBindingChange: { oldCoachID, newCoachID in
        await chatSession.prepareForStudentBindingChange(
          from: oldCoachID,
          to: newCoachID
        )
      },
      onboardingFlow: { _, onCompleted in
        OnboardingWizardFlow(
          studentId: studentId,
          repo: onboarding,
          draftStore: onboardingDraftStore,
          bind: studentBind,
          stash: pendingBindStore,
          onCompleted: onCompleted
        )
      },
      evaluationFlow: { _, onCompleted in
        // Single-page evaluation state replaces the 5 tabs (spec 033 D6).
        EvaluationPeriodView(
          studentID: studentId,
          dependencies: evaluationPeriodDependencies,
          onLogout: onLogout,
          onCompleted: onCompleted
        )
      },
      shell: { invitation in
        studentRoot(
          for: user, activeCoach: nil, chat: nil, allowsChat: false, invitation: invitation,
          onLogout: onLogout
        )
        .onAppear { studentVideoUploads?.suspendUnboundTraining(studentID: studentId) }
      },
      content: { activeCoach, refreshBinding in
        trainingServices(for: user, onLogout: onLogout) { logout in
          studentChatRoot(
            for: user, activeCoach: activeCoach, refreshBinding: refreshBinding, onLogout: logout)
        }
      }
    )
  }
  private var evaluationPeriodDependencies: EvaluationPeriodDependencies {
    EvaluationPeriodDependencies(
      evaluations: studentEvaluations,
      plans: studentPlans,
      logs: studentLogs,
      feedback: studentFeedback,
      e1rm: studentE1RM,
      readiness: studentReadiness,
      onboarding: studentOnboarding
    )
  }

  @ViewBuilder
  private func studentChatRoot(
    for user: User,
    activeCoach: ActiveCoachContext,
    refreshBinding: @escaping @MainActor @Sendable () async -> Void,
    onLogout: @escaping @MainActor () async -> Void
  ) -> some View {
    if let chatRepository {
      // Match the coach too: after a switch, a context built for the previous
      // coach still has the right user id and would otherwise be handed to the
      // new coach's UI.
      if let chat = chatSession.context, chat.currentUserID == user.id,
        chatSession.activeStudentCoachID == activeCoach.coachID
      {
        studentRoot(
          for: user, activeCoach: activeCoach, chat: chat, allowsChat: true, onLogout: onLogout)
      } else if chatSession.canActivateStudent(for: activeCoach.coachID) {
        ProgressView()
          .launchBlocking()
          .task(id: activeCoach.coachID) {
            await chatSession.activateStudent(
              repository: chatRepository,
              currentUserID: user.id,
              activeCoachID: activeCoach.coachID,
              refreshBinding: refreshBinding
            )
          }
      } else {
        ProgressView()
          .launchBlocking()
      }
    } else {
      studentRoot(
        for: user, activeCoach: activeCoach, chat: nil, allowsChat: true, onLogout: onLogout)
    }
  }
  private func studentRoot(
    for user: User,
    activeCoach: ActiveCoachContext?,
    chat: ChatSessionContext?,
    allowsChat: Bool,
    invitation: StudentBindingInvitation? = nil,
    onLogout: @escaping @MainActor () async -> Void
  ) -> some View {
    StudentRootView(
      studentID: user.id,
      loginIdentifier: BuildConfig.buildTrack == .china ? user.studentDisplayName : user.phone,
      plans: studentPlans, logs: studentLogs, feedback: studentFeedback,
      videoMarkers: videoMarkers, e1rm: studentE1RM, readiness: studentReadiness,
      videoUploads: studentVideoUploads, onboarding: studentOnboarding,
      evaluationSummaries: studentEvaluationSummaries, summaryReadStore: summaryReadStore,
      onLogout: onLogout, onWithdrawConsent: { await session.withdrawPrivacyConsent() },
      account: studentAccount,
      restTimerActivityController: restTimerActivityController, invitation: invitation,
      allowsChat: allowsChat, chat: chat?.repository, currentUserID: chat?.currentUserID,
      inbox: chat?.inbox, sendCoordinator: chat?.sendCoordinator, activeCoach: activeCoach,
      onBindingInvalidated: { await chatSession.reportBindingInvalidation() },
      pushRoute: pushRouteBinding
    )
  }
}

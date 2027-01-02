// swiftlint:disable file_length
import AppShell
import ChatUI
import CoachKit
import CoreModels
import DesignSystem
import Networking
import RepositoryContracts
import StudentKit
import SwiftData
import SwiftUI
import UserNotifications

@main
@MainActor
// swiftlint:disable:next type_body_length
struct MeetPRApp: App {
  @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  @Environment(\.scenePhase) private var scenePhase
  private let draftStore: DraftStore
  #if DEMO_MODE && DEMO_USER_STUDENT
    private let showcase: DemoShowcaseScreen?
  #endif
  private let rootView: RootView
  private let restTimerActivityController: RestTimerLiveActivityController
  #if !DEMO_MODE
    private let pushNotificationDelegate: PushNotificationDelegate
  #endif
  @State private var session: Session
  init() {
    MeetResultFirstLaunch.record()
    let draftStore = DraftStore.shared
    self.draftStore = draftStore
    let restTimerActivityController = RestTimerLiveActivityController.shared
    self.restTimerActivityController = restTimerActivityController
    restTimerActivityController.cleanUpAllActivities()

    #if DEMO_MODE && DEMO_USER_STUDENT
      if let scene = DemoShowcase.launch() {
        let screen = DemoShowcaseScreen(scene: scene)
        showcase = screen
        rootView = RootView(draftStore: draftStore)
        _session = State(initialValue: screen.session)
        return
      }
      showcase = nil
    #endif
    let dependencies = Self.makeRootDependencies(draftStore: draftStore)
    rootView = dependencies.rootView
    _session = State(initialValue: dependencies.session)
    #if !DEMO_MODE
      let notificationDelegate = PushNotificationDelegate(
        registrar: dependencies.pushRegistrar,
        localRouting: { userInfo in
          guard
            let destination = UploadFailureDestination(notificationUserInfo: userInfo)
          else { return false }
          UploadFailureNavigation.shared.openFailedAttachment(destination)
          return true
        }
      )
      pushNotificationDelegate = notificationDelegate
      AppDelegate.pushRegistrar = dependencies.pushRegistrar
      UNUserNotificationCenter.current().delegate = notificationDelegate
    #endif
  }

  #if DEMO_MODE
    /// Demo evaluation funnel (spec 033): one pending receive-queue card +
    /// live evaluation periods for the two in-evaluation roster students.
    /// Queue accepts mint periods into the same shared store.
    private static func makeDemoEvaluationFunnel() -> DemoEvaluationFunnel {
      let evaluationStore = InMemoryEvaluationPeriodStore(
        seed: CoachDemoSeed.evaluationPeriods(coachId: StudentDemoSeed.coachID)
      )
      return DemoEvaluationFunnel(
        bindQueue: InMemoryCoachBindQueueRepository(
          coachId: StudentDemoSeed.coachID,
          seed: CoachDemoSeed.pendingBindRequests(),
          evaluationStore: evaluationStore
        ),
        evaluations: InMemoryCoachEvaluationRepository(store: evaluationStore),
        summaries: InMemoryCoachEvaluationSummaryRepository(coachId: StudentDemoSeed.coachID),
        profiles: InMemoryCoachStudentProfileReader(
          profiles: [
            StudentDemoSeed.makeOnboardingProfile(studentID: CoachDemoSeed.queueStudentID)
          ]
        )
      )
    }

    private static func makeDemoChatDependencies(
      user: User,
      draftStore: DraftStore,
      emptyConversation: Bool
    ) -> DemoChatDependencies {
      let controller = ChatSessionController()
      let arguments = ProcessInfo.processInfo.arguments
      let student = BuildConfig.buildTrack == .china && user.role == .coachedStudent
      let login = student && arguments.contains("-phone-login")
      let phoneDemo = login || (student && arguments.contains("-phone-bind"))
      let store: any TokenStoring
      if login {
        store = InMemoryTokenStore()
      } else if phoneDemo {
        var seed = user
        seed.name = nil
        seed.phone = "lin@example.com"
        store = InMemoryTokenStore(
          access: DemoUserSeed.accessToken, refresh: DemoUserSeed.refreshToken, user: seed)
      } else {
        store = DemoTokenStore.forLaunch(user: user)
      }
      let session = Session(
        auth: DemoAuthRepository(user: user, phoneDemo: phoneDemo),
        tokenStore: store,
        onLogout: {
          await controller.cancelAllAndWaitForCleanup()
          try? await draftStore.deleteAll()
        }
      )
      return DemoChatDependencies(
        session: session,
        controller: controller,
        repository: InMemoryChatRepository(
          currentUserID: user.id,
          seed: DemoChatSeed.make(for: user, emptyConversation: emptyConversation)
        )
      )
    }

    private static func makeDemoVideoQueue() -> InMemoryCoachVideoQueueRepository {
      let items = CoachDemoSeed.pendingVideos()
      let playbackURLs: [UUID: URL]
      if let videoURL = Bundle.main.url(
        forResource: "coach-demo-video",
        withExtension: "mp4"
      ) {
        playbackURLs = Dictionary(
          uniqueKeysWithValues: items.map { ($0.id, videoURL) }
        )
      } else {
        playbackURLs = [:]
      }
      return InMemoryCoachVideoQueueRepository(
        seed: items,
        playbackURLs: playbackURLs
      )
    }

    private static func makeRootDependencies(
      draftStore: DraftStore
    ) -> (rootView: RootView, session: Session) {
      // DEMO_USER_STUDENT is read here in the app target, NOT inside AppShell:
      // Xcode does not propagate the app target's compilation conditions to its
      // SPM package deps, so the chosen user must be injected down.
      #if DEMO_USER_STUDENT
        let demoUser = DemoUserSeed.coachedStudent
      #else
        let demoUser = DemoUserSeed.coach
      #endif
      let studentState = DemoStudentState.make(
        scenario: DemoEmptyStateScenario.launchValue,
        includesTodayByDefault: demoUser.role != .coachedStudent
      )
      // Seed the student projection so the demo shows a real plan (today/week)
      // without a coach publish round-trip.
      let planStore = InMemoryPlanStore(
        seed: studentState.plan.map { [StudentDemoSeed.studentID: $0] } ?? [:])
      let chat = makeDemoChatDependencies(
        user: demoUser,
        draftStore: draftStore,
        emptyConversation: studentState.hasEmptyConversation
      )
      let funnel = makeDemoEvaluationFunnel()
      return (
        rootView: makeDemoRootView(
          studentState: studentState,
          planStore: planStore,
          chat: chat,
          funnel: funnel,
          draftStore: draftStore
        ),
        session: chat.session
      )
    }

    private static var selfTrainSeed: SelfTrainSeed? {
      #if DEMO_USER_STUDENT
        SelfDemo.launch(ProcessInfo.processInfo.arguments)?.makeSeed()
      #else
        nil
      #endif
    }

    private static func makeDemoRootView(
      studentState: DemoStudentState,
      planStore: InMemoryPlanStore,
      chat: DemoChatDependencies,
      funnel: DemoEvaluationFunnel,
      draftStore: DraftStore
    ) -> RootView {
      let markerRepository = makeDemoVideoMarkers(studentState: studentState)
      let launchHangRepositories = makeLaunchHangRepositories()
      let history = DemoStudentState.history
      return RootView(
        coachPlans: launchHangRepositories?.plans
          ?? InMemoryPlanRepository.preview(store: planStore),
        // Demo coach: personal (used 23) + unused single-use + 6-day
        // time-limited seed codes (spec 031 D10).
        coachInviteCodes: InMemoryInviteCodeRepository(
          coachId: StudentDemoSeed.coachID,
          seed: InMemoryInviteCodeRepository.demoSeed(coachId: StudentDemoSeed.coachID)
        ),
        coachBindQueue: funnel.bindQueue,
        coachEvaluations: funnel.evaluations,
        coachEvaluationSummaries: funnel.summaries,
        coachStudentProfiles: funnel.profiles,
        studentPlans: (history as (any StudentPlanRepository)?) ?? launchHangRepositories?
          .studentPlans
          ?? demoStudentPlans(store: planStore),
        studentLogs: demoStudentLogs(studentState.trainingLogs),
        studentFeedback: makeDemoStudentFeedback(studentState: studentState),
        videoMarkers: markerRepository,
        studentE1RM: InMemoryE1RMRepository(
          seedPoints: studentState.e1rmPoints,
          seedPRs: studentState.prEvents
        ),
        studentVideoUploads: history?.videoServices ?? .demo(), selfTrainSeed: selfTrainSeed,
        restTimerActivityController: RestTimerLiveActivityController.shared,
        // Demo student: accepted bond + completed profile → the BindGate
        // falls straight through to the 5 tabs; no wizard, no enter-code
        // (spec 031 D10 — the DEMO_USER_STUDENT path stays gate-free).
        studentBind: InMemoryBindRepository(
          studentId: StudentDemoSeed.studentID,
          validCodes: ProcessInfo.processInfo.arguments.contains("-spec085-onboarding")
            ? [
              "ABCDEFGH23": .init(coachId: StudentDemoSeed.coachID, coachDisplayName: "Demo coach")
            ]
            : [:],
          seed: history?.unbound == true
            || ProcessInfo.processInfo.arguments.contains("-spec085-onboarding")
            ? nil : StudentDemoSeed.makeAcceptedBindRequest(studentID: StudentDemoSeed.studentID)
        ),
        studentOnboarding: InMemoryOnboardingRepository(
          studentId: StudentDemoSeed.studentID,
          seed: studentState.profile, seedRecentBodyWeights: true
        ),
        // 训练视频 inbox: boot straight into a populated queue (spec 042).
        coachVideoQueue: makeDemoVideoQueue(),
        exerciseStats: makeDemoExerciseStats(studentState: studentState),
        chatSession: chat.controller,
        chatRepository: chat.repository,
        draftStore: draftStore,
        analyticsMode: .disabled
      )
    }

    private static func makeLaunchHangRepositories() -> (
      plans: any PlanRepository, studentPlans: any StudentPlanRepository
    )? {
      #if COACH_LAUNCH_HANG_TESTING
        ProcessInfo.processInfo.arguments.contains("-coach-launch-hang-fixture")
          ? CoachFlexibleDayDemoView.launchHangRepositories() : nil
      #else
        nil
      #endif
    }

    private static func makeDemoExerciseStats(
      studentState: DemoStudentState
    ) -> InMemoryCoachExerciseStatsRepository {
      let grouped = Dictionary(
        grouping: studentState.e1rmPoints.compactMap { point in
          point.family.map { ($0, point) }
        }, by: \.0)
      let series = grouped.mapValues { entries in
        CoachExerciseStatsSnapshot.FamilySeries(
          points: entries.map { entry in
            .init(
              date: entry.1.computedAt,
              valueKg: NSDecimalNumber(value: entry.1.e1RMKg).decimalValue
            )
          },
          trend: .new
        )
      }
      let headlines = series.compactMapValues { familySeries in
        familySeries.points.map(\.valueKg).max().map {
          CoachExerciseStatsSnapshot.E1RMValue(valueKg: $0)
        }
      }
      let oneRM: [LiftFamily: Decimal] = [
        .squat: studentState.profile.squat1RMKg,
        .bench: studentState.profile.bench1RMKg,
        .deadlift: studentState.profile.deadlift1RMKg,
      ].compactMapValues { $0 }
      let snapshot = CoachExerciseStatsSnapshot(
        e1RMByFamily: headlines,
        seriesByFamily: series,
        oneRMByFamily: oneRM
      )
      return InMemoryCoachExerciseStatsRepository(
        snapshots: [StudentDemoSeed.studentID: snapshot]
      )
    }

    private static func makeDemoVideoMarkers(
      studentState: DemoStudentState
    ) -> InMemoryVideoMarkerRepository {
      let pendingVideoIDs = CoachDemoSeed.pendingVideos().map(\.id)
      let feedbackVideoIDs = studentState.feedback.compactMap(\.videoID)
      let videoIDs = Array(Set(pendingVideoIDs + feedbackVideoIDs))
      let timestamp = Date(timeIntervalSince1970: 1_775_000_000)
      let markers = videoIDs.flatMap { videoID in
        [
          VideoMarker(
            id: UUID(),
            videoID: videoID,
            coachID: StudentDemoSeed.coachID,
            timeMilliseconds: 2_800,
            level: .info,
            note: "保持核心收紧",
            createdAt: timestamp,
            attachmentID: UUID(),
            annotationURL: URL(
              string: "https://placehold.co/1200x675/111111/D9A441.png?text=MeetPR+Annotation"
            ),
            annotationExpiresIn: 900
          ),
          VideoMarker(
            id: UUID(),
            videoID: videoID,
            coachID: StudentDemoSeed.coachID,
            timeMilliseconds: 6_400,
            level: .warn,
            note: "注意动作深度",
            createdAt: timestamp.addingTimeInterval(1)
          ),
        ]
      }
      return InMemoryVideoMarkerRepository(
        seed: markers,
        coachID: StudentDemoSeed.coachID
      )
    }

    private static func makeDemoStudentFeedback(
      studentState: DemoStudentState
    ) -> InMemoryStudentFeedbackRepository {
      guard
        let videoURL = Bundle.main.url(
          forResource: "coach-demo-video",
          withExtension: "mp4"
        )
      else {
        return InMemoryStudentFeedbackRepository(seed: studentState.feedback)
      }
      let playbackURLs = Dictionary(
        uniqueKeysWithValues: studentState.feedback.compactMap { feedback in
          feedback.videoID.map { ($0, videoURL) }
        }
      )
      return InMemoryStudentFeedbackRepository(
        seed: studentState.feedback,
        playbackURLs: playbackURLs
      )
    }
  #else
    private struct LiveChatDependencies {
      let session: Session
      let controller: ChatSessionController
      let repository: NetworkChatRepository
    }

    private struct LiveRootDependencies {
      let rootView: RootView
      let session: Session
      let pushRegistrar: PushRegistrar
    }

    private static func makeSession(
      api: APIClient,
      draftStore: DraftStore,
      chatSession: ChatSessionController
    ) -> Session {
      let auth: any AuthRepository = NetworkingAuthRepository(api: api)
      let tokenStore: any TokenStoring = KeychainTokenStore()
      let session = Session(
        auth: auth,
        tokenStore: tokenStore,
        onLogout: {
          await chatSession.cancelAllAndWaitForCleanup()
          try? await draftStore.deleteAll()
        }
      )
      session.bind(to: api)
      return session
    }

    private static func makeLiveChatDependencies(
      api: APIClient,
      draftStore: DraftStore
    ) -> LiveChatDependencies {
      let controller = ChatSessionController()
      let session = makeSession(
        api: api,
        draftStore: draftStore,
        chatSession: controller
      )
      controller.configureRealtime(baseURL: BuildConfig.backendBaseURL, session: session)
      return LiveChatDependencies(
        session: session,
        controller: controller,
        repository: NetworkChatRepository(
          apiClient: api,
          session: session,
          uploader: OSSPartUploader()
        )
      )
    }

    // swiftlint:disable:next function_body_length
    private static func makeRootDependencies(
      draftStore: DraftStore
    ) -> LiveRootDependencies {
      let api = APIClient.shared
      let chat = makeLiveChatDependencies(api: api, draftStore: draftStore)
      let pushRegistrar = PushRegistrar(apiClient: api, session: chat.session)
      return LiveRootDependencies(
        rootView: RootView(
          coachPlans: BackendPlanRepository(
            api: api, session: chat.session, cache: PlanCache()),
          coachInviteCodes: BackendInviteCodeRepository(api: api, session: chat.session),
          // Coach receive queue + evaluation funnel (spec 033).
          coachBindQueue: BackendCoachBindQueueRepository(api: api, session: chat.session),
          coachEvaluations: BackendCoachEvaluationRepository(api: api, session: chat.session),
          coachEvaluationSummaries: BackendCoachEvaluationSummaryRepository(
            api: api, session: chat.session),
          coachStudentProfiles: BackendCoachStudentProfileReader(api: api, session: chat.session),
          studentPlans: BackendStudentPlanRepository(
            api: api,
            session: chat.session,
            cache: StudentPlanCache()
          ),
          studentLogs: BackendStudentTrainingLogRepository(
            api: api,
            session: chat.session,
            cache: .shared
          ),
          studentFeedback: BackendStudentFeedbackRepository(
            api: api,
            session: chat.session,
            cache: FeedbackCache()
          ),
          videoMarkers: BackendVideoMarkerRepository(api: api, session: chat.session),
          // e1RM stays fully on-device in V0.1 (spec 028 persistence ladder):
          // JSON files under Documents/e1rm/, no backend endpoint.
          studentE1RM: LocalE1RMRepository(),
          studentReadiness: BackendReadinessRepository(api: api, session: chat.session),
          // Set-video uploads (spec 027): backend /uploads/* pipeline; the
          // setLog ↔ attachment mapping persists on-device only in V0.1.
          studentVideoUploads: .backend(
            api: api, session: chat.session,
            prepareSession: { await chat.session.bootstrap() }),
          restTimerActivityController: RestTimerLiveActivityController.shared,
          // Bind + onboarding are cache-free by design (spec 031/032 §9):
          // both must read live server state.
          studentBind: BackendBindRepository(api: api, session: chat.session),
          studentOnboarding: BackendOnboardingRepository(api: api, session: chat.session),
          // Evaluation funnel (spec 033) — all cache-free by design.
          studentEvaluations: BackendStudentEvaluationRepository(api: api, session: chat.session),
          studentEvaluationSummaries: BackendEvaluationSummaryRepository(
            api: api, session: chat.session),
          studentAccount: BackendAccountRepository(api: api, session: chat.session),
          summaryReadStore: UserDefaultsEvaluationSummaryReadStore(),
          // Coach-side video wall (spec 029 second pass): server-side
          // metadata + per-item presigned playback URLs.
          coachStudentVideos: BackendCoachStudentVideoRepository(api: api, session: chat.session),
          // Coach growth reads the same server aggregates as web; never
          // recompute e1RM from local set logs.
          exerciseStats: BackendCoachExerciseStatsRepository(
            api: api, session: chat.session),
          chatSession: chat.controller,
          chatRepository: chat.repository,
          draftStore: draftStore,
          analyticsMode: .live,
          pushRegistrar: pushRegistrar
        ),
        session: chat.session,
        pushRegistrar: pushRegistrar
      )
    }
  #endif

  @AppStorage(MeetPRAppearance.storageKey)
  private var studentAppearanceRaw = MeetPRAppearance.defaultPreference.rawValue

  private var preferredAppColorScheme: ColorScheme? {
    #if DEMO_MODE && !DEMO_USER_STUDENT
      if ProcessInfo.processInfo.arguments.contains("-demo-invite-share-cn") {
        return ProcessInfo.processInfo.arguments.contains("-demo-invite-share-dark")
          ? .dark : .light
      }
      if ProcessInfo.processInfo.arguments.contains("-spec092-coach"),
        ProcessInfo.processInfo.arguments.contains("-spec092-dark")
      {
        return .dark
      }
    #endif
    guard case .authenticated(let user) = session.state else {
      // ⚖️ 2026-07-30: auth/login and bootstrap open light, matching the
      // student roots they lead into (the v3 login mockup is light-only).
      // Every authenticated root is light too now, so nothing flips on sign-in.
      return .light
    }
    switch user.role {
    case .coach, .unknown:
      // ⚖️ 2026-07-30: 教练端恒亮(样机只有浅色一版).
      return .light
    case .coachedStudent, .selfTrainStudent:
      // ⚖️ 2026-07-28: student roots open in light mode by default; the user
      // can pin dark or system-following in 我的 → 外观.
      return
        (MeetPRAppearance(rawValue: studentAppearanceRaw)
        ?? MeetPRAppearance.defaultPreference).colorScheme
    }
  }

  @ViewBuilder
  private var appContent: some View {
    #if DEMO_MODE && DEMO_USER_STUDENT
      if let showcase, case .authenticated = session.state {
        showcase
      } else if let scenario = ProfileDemoScenario.launchValue,
        case .authenticated = session.state
      {
        ProfileDemoScene(scenario: scenario, onLogout: { await session.logout() })
      } else {
        rootView
      }
    #elseif DEMO_MODE
      if BuildConfig.coachAppEnabled, ProcessInfo.processInfo.arguments.contains("-spec092-coach") {
        CoachFlexibleDayDemoView()
      } else {
        rootView
          .environment(
            \.coachInvitationBuildTrack,
            ProcessInfo.processInfo.arguments.contains("-demo-invite-share-cn")
              ? .china : BuildConfig.buildTrack)
      }
    #else
      rootView
    #endif
  }

  var body: some Scene {
    WindowGroup {
      MinimumVersionGate { appContent }
        .launchSplash()
        .environment(session)
        #if DEMO_MODE && COACH_LAUNCH_HANG_TESTING
          .onAppear {
            CoachLaunchHangProbe.start()
          }
        #endif
        .task {
          await session.bootstrap()
        }
        .onChange(of: scenePhase) { _, phase in
          guard phase == .active else { return }
          restTimerActivityController.cleanUpExpiredActivities()
          Task {
            await session.applicationDidBecomeActive()
          }
        }
        .modelContainer(
          draftStore.modelContainer
        )
        .preferredColorScheme(preferredAppColorScheme)
    }
  }
}

/// Spec 110 layout fixtures (`--plan-handoff-demo current|joined`) take over the
/// demo student's plan and start from empty logs; otherwise the regular seed applies.
private func demoStudentPlans(store: InMemoryPlanStore) -> any StudentPlanRepository {
  #if DEMO_MODE && DEMO_USER_STUDENT
    if ProcessInfo.processInfo.arguments.contains("-failure-reps") {
      return InMemoryStudentPlanRepository(
        store: InMemoryPlanStore(seed: [StudentDemoSeed.studentID: FailureDemo.plan]),
        showsUpdateNotes: ProcessInfo.processInfo.arguments.contains("-update-notes"),
        demoSeenUpdate: 1)
    }
    if ProcessInfo.processInfo.arguments.contains("-demo-day-skip") {
      let seed = [StudentDemoSeed.studentID: StudentDemoSeed.daySkipPlan()]
      return InMemoryStudentPlanRepository(
        store: InMemoryPlanStore(seed: seed),
        showsUpdateNotes: ProcessInfo.processInfo.arguments.contains("-update-notes"),
        demoDaySkip: true)
    }
    if ProcessInfo.processInfo.arguments.contains("-update-notes") {
      return InMemoryStudentPlanRepository(store: store, showsUpdateNotes: true)
    }
  #endif
  return PlanHandoffDemoScenario.repository() ?? InMemoryStudentPlanRepository(store: store)
}

private func demoStudentLogs(
  _ seeded: any StudentTrainingLogRepository
) -> any StudentTrainingLogRepository {
  #if DEMO_MODE && DEMO_USER_STUDENT
    if ProcessInfo.processInfo.arguments.contains("-failure-reps") {
      return InMemoryStudentTrainingLogRepository(seed: FailureDemo.logs)
    }
    if ProcessInfo.processInfo.arguments.contains("-demo-day-skip") {
      return InMemoryStudentTrainingLogRepository()
    }
  #endif
  if PlanHandoffDemoScenario.enabled { return InMemoryStudentTrainingLogRepository() }
  return ProgressDemoScenario.logRepository(wrapping: seeded)
}

#if DEMO_MODE && DEMO_USER_STUDENT
  private enum FailureDemo {
    static let plan: StudentPlanView = {
      let local = Calendar.current
      var utc = Calendar(identifier: .gregorian)
      utc.timeZone = .gmt
      let now = Date.now
      let gymDay = local.date(byAdding: .hour, value: -4, to: now) ?? now
      let today =
        utc.date(from: local.dateComponents([.year, .month, .day], from: gymDay)) ?? gymDay
      let yesterday = today.addingTimeInterval(-86_400)
      let bench = exercise("暂停卧推", "Paused bench press", order: 0, weight: 82.5)
      let pull = exercise("引体向上", "Pull-up", order: 1, weight: nil)
      let legs = exercise("腿屈伸", "Leg extension", order: 2, weight: 45)
      let previous = StudentPlanExercise(
        id: UUID(), exercise: pull.exercise, sequenceIndex: 0,
        prescribedSets: (0..<2).map {
          PrescribedSet(id: UUID(), setIndex: $0, setType: .failed, loadMode: .bodyweight, reps: 1)
        })
      return StudentPlanView(
        cycleID: UUID(), weekIndex: 4, startDate: yesterday.addingTimeInterval(-21 * 86_400),
        days: [
          StudentPlanDay(
            id: UUID(), weekNumber: 4, dayOfWeek: 1, date: yesterday,
            completedAt: yesterday.addingTimeInterval(43_200), completionSource: "manual",
            exercises: [previous]),
          StudentPlanDay(
            id: UUID(), weekNumber: 4, dayOfWeek: 2, date: today, exercises: [bench, pull, legs]),
        ])
    }()

    static let logs: [StudentSetLog] = plan.days.flatMap { day -> [StudentSetLog] in
      if day.completedAt == nil && ProcessInfo.processInfo.arguments.contains("-update-notes") {
        return []
      }
      guard let first = day.exercises.first else { return [] }
      return first.prescribedSets.map { set in
        StudentSetLog(
          id: UUID(), studentID: StudentDemoSeed.studentID, planExerciseID: first.id,
          exerciseID: first.exercise.id, setIndex: set.setIndex,
          loggedAt: day.completedAt ?? .now, weightKg: set.weightKg,
          reps: set.setType.isFailure ? 1 - set.setIndex : 5, rpe: set.rpe, completed: true)
      }
    }

    private static func exercise(
      _ name: String, _ english: String, order: Int, weight: Decimal?
    ) -> StudentPlanExercise {
      let bench = order == 0
      return StudentPlanExercise(
        id: UUID(),
        exercise: Exercise(
          id: UUID(), name: name, nameEn: english,
          exerciseType: bench ? .mainLiftVariation : .accessory,
          mainLiftFamily: bench ? .bench : nil, isCompetitionLift: false, muscleGroups: [],
          equipment: bench ? [.barbell] : weight == nil ? [.bodyweight] : [.machine],
          createdAt: .now),
        sequenceIndex: order,
        prescribedSets: (0..<3).map {
          PrescribedSet(
            id: UUID(), setIndex: $0, setType: bench ? .working : .failed, weightKg: weight,
            loadMode: weight == nil ? .bodyweight : nil, reps: bench ? 5 : 1, rpe: bench ? 7 : nil)
        })
    }
  }
#endif

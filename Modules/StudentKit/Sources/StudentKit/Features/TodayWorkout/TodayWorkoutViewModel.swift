// swiftlint:disable file_length
import CoreModels
import Foundation
import Observation
import RepositoryContracts

@Observable
@MainActor
// swiftlint:disable:next type_body_length
public final class TodayWorkoutViewModel {
  public enum State: Equatable, Sendable {
    case idle
    case loading
    case loaded(plan: StudentPlanDay, drafts: [SetRowDraft])
    case recording(plan: StudentPlanDay, drafts: [SetRowDraft], rowIndex: Int)
    case noPlan
    case error(String)
  }
  public typealias SetRowDraft = TodayWorkoutSetRowDraft
  public typealias RestTimerState = TodayWorkoutRestTimerState

  /// Spec 107 walkthrough round 4: keep historical weight prefill paused.
  public static let historyWeightPrefillEnabledByDefault = false

  private struct RangeHistory: Equatable {
    var byLift: [LiftFamily: [E1RMHistoryPoint]] = [:]
    var coachRPE: [UUID: Decimal] = [:]
  }

  private struct LoadedDaySnapshot {
    let rangeHistory: RangeHistory
    let results: PlanLogsSnapshot
    var day: StudentPlanDay
    let ledger: StudentAddedLedgerRepair.SourceSnapshot?
    let drafts: [SetRowDraft]
    let accessoryPreviousLogs: [UUID: [Int: StudentSetLog]]
    let references: [UUID: ExerciseReference]
    let suggestionE1RMByExercise: [UUID: Double]
    let suggestionE1RMByLift: [LiftFamily: Double]
    let lastWeightByExercise: [UUID: Decimal]
  }

  private struct PlanLogsSnapshot {
    let cycleID: UUID
    let publishedAt: Date?
    let isAuthoritative: Bool
    var logs: [StudentSetLog]
    var noticeHistory: StudentWorkoutLogs?
    var lastReconciliation: (generation: Int, date: Date)?
  }

  private struct DraftIdentity: Hashable {
    let exerciseID: UUID
    let planExerciseSortOrder: Int
    let setIndex: Int
  }

  private struct QuickLogSlot: Hashable {
    let planExerciseID: UUID
    let setIndex: Int
  }

  private enum EditedDraftField: Hashable {
    case weight
    case reps
    case rpe
  }

  // Only student-added exercises can have a manual completion override.
  private var exerciseChecks: [UUID: [UUID: Bool]] = [:]
  private var enteredTrainingDayID: UUID?
  var allDayExpansion: [UUID: UUID] = [:]
  @ObservationIgnored var exerciseAdvanceSleep: @MainActor (Duration) async -> Void = {
    try? await Task.sleep(for: $0)
  }
  @ObservationIgnored private var exerciseAdvanceTask: Task<Void, Never>?
  private(set) var finishingExerciseID: UUID?
  private(set) var exerciseScrollTarget: UUID?
  private(set) var addedScrollTarget: UUID?
  @ObservationIgnored private var exerciseInteraction = 0
  @ObservationIgnored private(set) var automaticRepsRow: UUID?
  @ObservationIgnored var allDaySave: Task<Void, Never>?
  @ObservationIgnored private var editingFailure: FailureSlot?
  @ObservationIgnored private var heldResults: [FailureSlot: SavedSetResult] = [:]
  var allDayWriting = false
  var allDayEffortChoices: [UUID: ActualEffortMode] = [:]
  let swipeHint: AllDaySwipeHint
  private let effortDefaults: UserDefaults

  public private(set) var state: State = .idle
  var accessoryVideosLoaded = false
  private(set) var accessorySavingIDs: Set<UUID> = []
  private(set) var accessoryBatchInFlight = false
  @ObservationIgnored weak var planNotices: PlanNoticeSession?
  @ObservationIgnored var telemetry = WorkoutTelemetry()
  let restRing: RestRingSession
  private var lastRestSetID: UUID?
  public var restTimer: RestTimerState? {
    guard restRing.model.phase == .running, let endsAt = restRing.model.endsAt else { return nil }
    return RestTimerState(endsAt: endsAt, totalSeconds: restRing.model.totalSeconds)
  }
  public private(set) var planContext: TodayWorkoutPlanContext?
  private(set) var accessoryPreviousLogs: [UUID: [Int: StudentSetLog]] = [:]
  public private(set) var exerciseReferences: [UUID: ExerciseReference] = [:]
  /// Best trusted e1RM under the stricter suggestion-only RPE policy.
  public private(set) var suggestionE1RMByExercise: [UUID: Double] = [:]
  private var rangeHistory = RangeHistory()
  private(set) var suggestionE1RMByLift: [LiftFamily: Double] = [:]
  /// Latest logged weight per catalog exercise (variation/accessory fill).
  public private(set) var lastWeightByExercise: [UUID: Decimal] = [:]
  public private(set) var actionErrorMessage: String?
  public private(set) var onboardingProfile: OnboardingProfile?
  public private(set) var planDays: [StudentPlanDay] = []
  public private(set) var planProjection: StudentPlanView? {
    didSet {
      if oldValue?.cycleID != planProjection?.cycleID
        || oldValue?.handoff != planProjection?.handoff
      {
        pagingHandoff = nil
      }
    }
  }
  public private(set) var completionRevision = 0
  private var confirmingDayID: UUID?
  private var retryLaterDayID: UUID?
  private struct DeferredCompletion {
    let fillsRemaining: Bool
    var receipt: PlanDayCompletion?
  }
  private var deferredCompletions: [UUID: DeferredCompletion] = [:]
  private(set) var finishedOpenSetsDayID: UUID?
  // Keep the last loaded results for the strip while a completion invalidates the load cache.
  private var displayedLogs: [UUID: [StudentSetLog]] = [:]
  private(set) var completionDayID: UUID?
  var completionPhase: WorkoutCompletionFlowPhase? {
    didSet { completionDayID = completionPhase == nil ? nil : currentDay?.id }
  }
  /// The dock can offer a review of a handed-off day before that day has loaded here.
  func showReview(of dayID: UUID) {
    completionPhase = .review
    completionDayID = dayID
  }
  private(set) var isCompletionSending = false

  private var studentDraftCache: [UUID: [SetRowDraft]] = [:]
  var addedDatePins: [UUID: [UUID: String]] = [:]
  var addedLogs: [StudentAddedSetLog] = []
  private var addedHistorySnapshot: StudentWorkoutLogs?

  private var pendingDerivedRepairs: [UUID: Set<UUID>] = [:]
  var exerciseCatalog: [Exercise] = []
  private var hasLoadedExerciseCatalog = false
  var inlineCompletionFeedback = 0
  private(set) var inlineWarningFeedback = 0

  private(set) var setSyncQueue: SetSyncQueue?
  private(set) var setSyncCompletion: SetSyncCompletionCoordinator?
  private let plans: any StudentPlanRepository
  private let logs: any StudentTrainingLogRepository
  private let e1rmRepo: any E1RMRepository
  private let onboarding: (any OnboardingProfileReading)?
  private let restTimerSettings: any StudentRestTimerSettingsStoring
  private let historyWeightPrefillEnabled: Bool
  private let calendar: Calendar
  private let now: @Sendable () -> Date
  private let completionSleep: @MainActor @Sendable () async -> Void
  private var currentStudentID: UUID?
  private(set) var warmups: WarmupSync?
  var warmupRoute: WarmupRoute?
  var justFinishedWarmupID: UUID?

  private var loadGeneration = 0
  private var weekDateRevisionAtLoad = 0
  private var interactionAtLoad = 0
  private var skipConflictDayID: UUID?

  private func beginPlanLoad() {
    warmups?.retry()
    loadGeneration += 1
    // Capture before fetching the plan, profile and workout logs in parallel.
    weekDateRevisionAtLoad = weekDates?.writes.revision ?? 0
    interactionAtLoad = planInteractionRevision
  }
  private var recordingGeneration = 0
  private var pendingPersist: Task<Bool, Never>?
  private var planLogsSnapshot: PlanLogsSnapshot?
  private(set) var unconfirmedSettledDays: Set<UUID> = []
  private(set) var isCompletionMutationInFlight = false
  private var editedDraftFields: [DraftIdentity: Set<EditedDraftField>] = [:]
  private var planRefreshThrottle = StudentTodayRefreshThrottle()
  // Retry memo for one quick-log attempt: keyed by (day, training date) so an
  // in-sheet retry resumes at the failed set, while a changed date or a fresh
  // sheet (`makeQuickLogPlan`) starts over — the backend upsert makes a
  // rewrite of already-stored slots harmless.
  private var quickLogAttemptKey: String?
  private var quickLogWrittenSlots: Set<QuickLogSlot> = []

  public init(
    plans: any StudentPlanRepository,
    logs: any StudentTrainingLogRepository,
    e1rm: any E1RMRepository = InMemoryE1RMRepository(),
    setSyncQueue: SetSyncQueue? = nil,
    setSyncSleep: @escaping @MainActor () async -> Void = {
      try? await Task.sleep(for: .seconds(20))
    },
    onboarding: (any OnboardingProfileReading)? = nil,
    restTimerSettings: any StudentRestTimerSettingsStoring =
      UserDefaultsRestTimerSettingsStore(),
    restTimerActivityController: any RestTimerActivityControlling =
      NoOpRestTimerActivityController(),
    historyWeightPrefillEnabled: Bool = TodayWorkoutViewModel.historyWeightPrefillEnabledByDefault,
    effortDefaults: UserDefaults = .standard,
    calendar: Calendar = .current,
    now: @escaping @Sendable () -> Date = { Date() },
    completionSleep: @escaping @MainActor @Sendable () async -> Void = {
      try? await Task.sleep(for: .seconds(30))
    }
  ) {
    self.setSyncQueue = setSyncQueue
    self.setSyncCompletion = setSyncQueue.map {
      SetSyncCompletionCoordinator(queue: $0, sleep: setSyncSleep)
    }
    swipeHint = AllDaySwipeHint(defaults: effortDefaults)
    self.effortDefaults = effortDefaults
    self.plans = plans
    self.logs = logs
    self.e1rmRepo = e1rm
    self.onboarding = onboarding
    self.restTimerSettings = restTimerSettings
    self.restRing = RestRingSession(
      controller: restTimerActivityController, now: now, feedback: RestRingFeedback.emit)
    self.historyWeightPrefillEnabled = historyWeightPrefillEnabled
    self.calendar = calendar
    self.now = now
    self.completionSleep = completionSleep
  }

  /// Recheck both UI interaction and model revisions after every suspension point.
  private var planInteractionRevision = 0
  private var navigationCount = 0
  private var refreshingSkip = false
  private var catchUpSkip = false
  private var needsSkipRefresh = false

  var tracksDaySkip: Bool {
    planProjection?.daySkipEnabled == true || planDays.contains { $0.skip != nil }
  }

  var canResumeSkipRefresh: Bool {
    needsSkipRefresh && navigationCount == 0 && !refreshingSkip && canBrowsePlan
      && skipSession.draft == nil && !skipSession.busy
  }

  func invalidatePlanNavigation() { planInteractionRevision += 1 }

  private func navigationGuard(isSafe: @escaping () -> Bool) -> () -> Bool {
    beginPlanLoad()
    let generation = loadGeneration
    let recording = recordingGeneration
    let interaction = planInteractionRevision
    return {
      generation == self.loadGeneration && recording == self.recordingGeneration
        && interaction == self.planInteractionRevision && self.canBrowsePlan && isSafe()
    }
  }

  private var handoffIsSynced: Bool {
    setSyncQueue?.pendingCount ?? 0 == 0
      && (setSyncQueue?.completionGate.pendingDays.isEmpty ?? true)
  }

  /// Called only at a safe entry boundary, never by a background refresh.
  func enterTraining(
    preservingSelectionFor conflictPlan: UUID? = nil, isSafe: @escaping () -> Bool = { true }
  ) async {
    guard canBrowsePlan, isSafe(), let studentID = currentStudentID else { return }
    guard handoffIsSynced else {
      // Pending writes still block promotion to a new cycle. Makeup alone
      // must not hold the selection on the old day when the tab is reopened.
      if currentDay?.completedAt != nil, let queue = setSyncQueue,
        queue.completionGate.pendingDays.isEmpty,
        !queue.records.contains(where: \.holdsPlanSelection)
      {
        await returnToCurrentPlan(isSafe: isSafe)
      }
      return
    }
    planNotices?.invalidate()
    navigationCount += 1
    defer { navigationCount -= 1 }
    let canApply = navigationGuard { isSafe() && self.handoffIsSynced }
    do {
      let source = try await WorkoutPlanLoad.read(from: plans, studentID: studentID)
      let plan = source.plan
      guard canApply() else { return }
      if let conflictPlan, let plan, plan.cycleID == conflictPlan,
        let currentDay, plan.days.contains(where: { $0.id == currentDay.id })
      {
        applyPlanProjection(plan)
        await receivePlanNotices(source, studentID: studentID)
        return
      }
      guard
        try await applyPlan(
          plan, dayID: nil, studentID: studentID,
          generation: loadGeneration, recordingGeneration: recordingGeneration,
          allowsCycleChange: true, isSafe: canApply)
      else { return }
      if !isPreviewingPlan { handoffCurrentPlan = nil }
      if conflictPlan != nil { weekDates?.selectionRevision += 1 }
      await receivePlanNotices(source, studentID: studentID)
    } catch {
      // Offline entries retain the cached current cycle and its pending work.
    }
  }

  private(set) var skipSession = DaySkipSession()
  private(set) var defaultDayID: UUID?
  private var handoffCurrentPlan: StudentPlanView?
  private var displayedPlanStatus: StudentPlanHandoff.Status? {
    planProjection?.handoff?.plans.first { $0.id == planProjection?.cycleID }?.status
  }
  var currentPlanSkipEnabled: Bool {
    (handoffCurrentPlan ?? planProjection)?.daySkipEnabled == true
  }

  var browsingPastPlan: Bool { displayedPlanStatus == .past }
  var isPreviewingPlan: Bool { displayedPlanStatus == .upcoming }
  var weekDates: WeekDateSession?
  var displayedPlan: StudentPlanView? {
    guard let planProjection, !isPreviewingPlan, !browsingPastPlan else { return planProjection }
    return weekDates?.preview(planProjection) ?? planProjection
  }
  private var emptyCycles: Set<UUID> = []
  private var pagingHandoff: StudentPlanHandoff?
  var handoff: StudentPlanHandoff? {
    // A write can enter or leave the queue after the foreground refresh.
    if let pagingHandoff, browsingPastPlan || isPreviewingPlan || handoffIsSynced {
      return pagingHandoff
    }
    return planProjection?.handoff ?? handoffCurrentPlan?.handoff
  }

  func canReloadWeekDates(for planID: UUID) -> Bool {
    currentStudentID != nil && canBrowsePlan && handoffIsSynced && !browsingPastPlan
      && !isPreviewingPlan && planProjection?.cycleID == planID
  }

  func adjacentPlan(forward: Bool) -> StudentPlanHandoff.Entry? {
    guard let entries = handoff?.plans,
      let index = entries.firstIndex(where: { $0.id == displayedPlan?.cycleID })
    else { return nil }
    let candidates =
      forward ? Array(entries.dropFirst(index + 1)) : Array(entries.prefix(index).reversed())
    return candidates.first { $0.totalTrainingDays > 0 || !emptyCycles.contains($0.id) }
  }

  var canBrowsePlan: Bool {
    guard !allDayWriting, !isCompletionMutationInFlight, completionPhase == nil,
      accessorySavingIDs.isEmpty, !accessoryBatchInFlight
    else { return false }
    if case .recording = state { return false }
    return true
  }

  func browseAdjacentPlan(forward: Bool, isSafe: @escaping () -> Bool = { true }) async {
    guard canBrowsePlan, isSafe(), adjacentPlan(forward: forward) != nil,
      let studentID = currentStudentID
    else { return }
    cancelExerciseAdvance()
    navigationCount += 1
    defer { navigationCount -= 1 }
    let canApply = navigationGuard(isSafe: isSafe)
    do {
      guard
        let (entry, detail) = try await adjacentDetail(
          forward: forward, student: studentID, canApply: canApply)
      else { return }
      var plan = detail
      plan.handoff = handoff
      let current = handoffCurrentPlan ?? planProjection
      let days = StudentPlanSequence.trainingDays(in: plan)
      guard
        try await applyPlan(
          plan, dayID: forward ? days.first?.id : days.last?.id, studentID: studentID,
          generation: loadGeneration, recordingGeneration: recordingGeneration,
          allowsCycleChange: true, isSafe: canApply)
      else { return }
      editedDraftFields.removeAll()
      handoffCurrentPlan = entry.status == .current && handoffIsSynced ? nil : current
    } catch {
      if canApply() { actionErrorMessage = Self.loadErrorMessage(for: error) }
    }
  }

  // A zero handoff total can mean either no prescription or every day approved.
  private func adjacentDetail(forward: Bool, student: UUID, canApply: () -> Bool) async throws
    -> (StudentPlanHandoff.Entry, StudentPlanView)?
  {
    while let entry = adjacentPlan(forward: forward) {
      let detail = try await plans.fetchPlan(id: entry.id, studentID: student)
      guard canApply() else { return nil }
      if let detail, detail.cycleID == entry.id,
        entry.totalTrainingDays > 0 || detail.days.contains(where: { $0.skip?.status == .approved })
      {
        return (entry, detail)
      }
      guard entry.totalTrainingDays == 0 else { return nil }
      emptyCycles.insert(entry.id)
    }
    return nil
  }

  // A nil selection asks the plan to choose a day. Compare again once it is resolved.
  func prepareForWorkoutSelection(dayID: UUID?, studentID: UUID) {
    connectWarmups(studentID: studentID)
    guard currentStudentID != studentID || (dayID != nil && dayID != currentDay?.id) else {
      return
    }
    // A reward waits until another day has actually loaded: the switch can still fail.
    if let currentStudentID, currentStudentID != studentID { completionPhase = nil }
    clearFinishedOpenSets()
    cancelExerciseAdvance()
    swipeHint.cancel()
    lastRestSetID = nil
  }

  func loadBrowsingDay(_ dayID: UUID?) async {
    guard browsingPastPlan || isPreviewingPlan, let studentID = currentStudentID,
      let plan = planProjection
    else {
      return
    }
    navigationCount += 1
    defer { navigationCount -= 1 }
    prepareForWorkoutSelection(dayID: dayID, studentID: studentID)
    beginPlanLoad()
    _ = try? await applyPlan(
      plan, dayID: dayID, studentID: studentID,
      generation: loadGeneration, recordingGeneration: recordingGeneration)
  }

  func returnToCurrentPlan(isSafe: @escaping () -> Bool = { true }) async {
    guard canBrowsePlan, isSafe(), let studentID = currentStudentID else { return }
    cancelExerciseAdvance()
    navigationCount += 1
    defer { navigationCount -= 1 }
    let canApply = navigationGuard(isSafe: isSafe)
    let cachedCurrent = handoffCurrentPlan ?? planProjection
    let fetched: StudentPlanView?
    if handoffIsSynced {
      do { fetched = try await plans.fetchCurrentPlan(studentID: studentID) } catch {
        fetched = cachedCurrent
      }
    } else {
      fetched = cachedCurrent
    }
    guard canApply() else { return }
    let plan = handoffIsSynced ? fetched : cachedCurrent
    let applied = try? await applyPlan(
      plan, dayID: nil, studentID: studentID,
      generation: loadGeneration, recordingGeneration: recordingGeneration,
      allowsCycleChange: true,
      isSafe: { canApply() && (self.handoffIsSynced || plan?.cycleID == cachedCurrent?.cycleID) })
    guard applied == true else { return }
    if !isPreviewingPlan { handoffCurrentPlan = nil }
  }

  private func resetPlanForAccountChange() {
    leaveTrainingPage()
    exerciseChecks.removeAll()
    displayedLogs = [:]
    unconfirmedSettledDays.removeAll()
    finishedOpenSetsDayID = nil
    retryLaterDayID = nil
    deferredCompletions.removeAll()
    editingFailure = nil
    heldResults.removeAll()
    needsSkipRefresh = false
    skipConflictDayID = nil
    catchUpSkip = false
    emptyCycles = []
    pagingHandoff = nil
    skipSession = DaySkipSession()
    defaultDayID = nil
    planProjection = nil
    planDays = []
    planContext = nil
    handoffCurrentPlan = nil
    state = .idle
  }

  private func prepareForLoad(studentID: UUID) {
    if currentStudentID != studentID {
      if currentStudentID != nil { telemetry = WorkoutTelemetry() }
      resetPlanForAccountChange()
      restoreAllDayEffortChoices(studentID: studentID)
      studentDraftCache = [:]
      addedDatePins = [:]
      addedLogs = []
      exerciseCatalog = []
      hasLoadedExerciseCatalog = false
      addedHistorySnapshot = nil
      planLogsSnapshot = nil
    } else if let day = currentDay, let drafts = currentDrafts {
      studentDraftCache[day.id] = drafts.filter { $0.isExtra || $0.isStudentAdded }
    }
    currentStudentID = studentID
    restRing.configure(student: studentID, preferences: restTimerSettings)
    if let setSyncQueue, setSyncQueue.studentID == studentID {
      observeSetSync(setSyncQueue)
    }
  }

  public func load(
    dayID: UUID?,
    studentID: UUID,
    preloadedPlan: StudentPlanView? = nil
  ) async {
    prepareForWorkoutSelection(dayID: dayID, studentID: studentID)
    planNotices?.invalidate()
    navigationCount += 1
    defer { navigationCount -= 1 }
    prepareForLoad(studentID: studentID)
    editedDraftFields = [:]
    beginPlanLoad()
    let generation = loadGeneration
    let startingRecordingGeneration = recordingGeneration
    let isInitialLoad = state == .idle
    if isInitialLoad { state = .loading }
    await acknowledgeUnacknowledgedPRs(studentID: studentID)
    if let queue = setSyncQueue, queue.studentID == studentID,
      let pendingDay = queue.completionGate.pendingDays.first
        ?? queue.records.first(where: \.holdsPlanSelection)?.dayID
    {
      await loadPendingPlan(
        pendingDay: pendingDay, dayID: dayID, studentID: studentID,
        generations: (generation, startingRecordingGeneration),
        isInitialLoad: isInitialLoad)
      return
    }
    if let preloadedPlan {
      await loadHandedOffPlan(
        preloadedPlan,
        dayID: dayID,
        studentID: studentID,
        generation: generation,
        recordingGeneration: startingRecordingGeneration
      )
      return
    }
    await loadRepositoryPlan(
      dayID: dayID,
      studentID: studentID,
      generation: generation,
      recordingGeneration: startingRecordingGeneration,
      isInitialLoad: isInitialLoad
    )
    await repairPendingResults(studentID: studentID)
  }

  private func loadPendingPlan(
    pendingDay: UUID, dayID: UUID?, studentID: UUID,
    generations: (load: Int, recording: Int), isInitialLoad: Bool
  ) async {
    let generation = generations.load
    let recordingGeneration = generations.recording
    do {
      guard
        let pendingPlan = try await plans.fetchPlan(containing: pendingDay, studentID: studentID)
      else { throw PlanDayCompletionError.unavailable }
      let profile = await fetchOnboardingProfile(studentID: studentID)
      guard canApplyLoad(generation, recordingGeneration: recordingGeneration) else {
        return
      }
      onboardingProfile = profile
      try await applyPlan(
        pendingPlan, dayID: pendingPlan.days.contains { $0.id == dayID } ? dayID : pendingDay,
        studentID: studentID, generation: generation,
        recordingGeneration: recordingGeneration)
    } catch {
      handleLoadError(
        error, isInitialLoad: isInitialLoad, generation: generation,
        recordingGeneration: recordingGeneration)
    }
  }

  func refreshCurrentPlan(
    dayID: UUID?, studentID: UUID, isSafe: () -> Bool = { true }
  ) async {
    let interaction = planInteractionRevision
    let startingRecordingGeneration = recordingGeneration
    let watchesSkip = tracksDaySkip
    func safeToApply() -> Bool {
      guard watchesSkip else { return true }
      guard currentStudentID == studentID else { return false }
      guard navigationCount == 0, interaction == planInteractionRevision, canBrowsePlan,
        startingRecordingGeneration == recordingGeneration,
        skipSession.draft == nil, !skipSession.busy, isSafe()
      else {
        needsSkipRefresh = true
        return false
      }
      return true
    }
    guard safeToApply() else { return }
    needsSkipRefresh = false
    prepareForWorkoutSelection(dayID: dayID, studentID: studentID)
    planNotices?.invalidate()
    currentStudentID = studentID
    restRing.configure(student: studentID, preferences: restTimerSettings)
    beginPlanLoad()
    let generation = loadGeneration

    do {
      let source = try await WorkoutPlanLoad.read(from: plans, studentID: studentID)
      guard safeToApply() else { return }
      // Paging follows the latest handoff. The visible plan keeps its own role until navigation.
      let browsing = browsingPastPlan || isPreviewingPlan
      if let displayed = planProjection, let fresh = source.plan,
        browsing || displayed.cycleID != fresh.cycleID
      {
        guard source.isFresh, !Task.isCancelled,
          canApplyLoad(generation, recordingGeneration: startingRecordingGeneration)
        else { return }
        if let list = fresh.handoff { pagingHandoff = list }
        try await refreshDisplayedCycle(
          displayed, current: fresh, student: studentID,
          generations: (generation, startingRecordingGeneration), isSafe: safeToApply)
        await receivePlanNotices(source, studentID: studentID)
        return
      }
      if try await applyPlan(
        source.plan, dayID: dayID, studentID: studentID, generation: generation,
        recordingGeneration: startingRecordingGeneration,
        onlyIfChanged: true, isSafe: safeToApply
      ) {
        await receivePlanNotices(source, studentID: studentID)
      }
    } catch {
      // Automatic refresh is best-effort. Keep the usable workout and any
      // in-progress input instead of replacing it with an error surface.
    }
  }

  // Approval of the last missed day can advance the server handoff before this
  // screen sees the decision. Confirm it on the old plan before changing cycles.
  private func refreshDisplayedCycle(
    _ displayed: StudentPlanView, current: StudentPlanView, student: UUID,
    generations: (Int, Int), isSafe: () -> Bool
  ) async throws {
    let (generation, recording) = generations
    let browsing = browsingPastPlan || isPreviewingPlan
    guard tracksDaySkip else {
      if browsing { await refreshBrowsingWarmups() }
      return
    }
    guard var previous = try await plans.fetchPlan(id: displayed.cycleID, studentID: student),
      previous.cycleID == displayed.cycleID, isSafe(),
      canApplyLoad(generation, recordingGeneration: recording)
    else { return }
    if !browsing, handoffIsSynced, let message = newlyApproved(in: previous) {
      guard
        try await applyPlan(
          current, dayID: nil, studentID: student, generation: generation,
          recordingGeneration: recording, allowsCycleChange: true,
          isSafe: { isSafe() && self.handoffIsSynced && self.canBrowsePlan })
      else { return }
      handoffCurrentPlan = nil
      skipSession.toast = message
      return
    }
    previous.handoff = handoffIsSynced ? current.handoff : displayed.handoff
    if try await applyPlan(
      previous, dayID: currentDay?.id, studentID: student, generation: generation,
      recordingGeneration: recording, onlyIfChanged: true, isSafe: isSafe)
    {
      handoffCurrentPlan = previous.cycleID == current.cycleID ? nil : current
    }
  }

  func refreshCurrentPlanIfAllowed(
    dayID: UUID?,
    studentID: UUID,
    at date: Date, fromChat: Bool = false, isSafe: () -> Bool = { true }
  ) async {
    guard !fromChat || tracksDaySkip else { return }
    if tracksDaySkip {
      if refreshingSkip {
        catchUpSkip = true
        return
      }
      refreshingSkip = true
      defer {
        refreshingSkip = false
        catchUpSkip = false
      }
      await refreshCurrentPlan(dayID: dayID, studentID: studentID, isSafe: isSafe)
      if catchUpSkip, currentStudentID == studentID, tracksDaySkip, !needsSkipRefresh {
        await refreshCurrentPlan(dayID: currentDay?.id, studentID: studentID, isSafe: isSafe)
      }
      return
    }
    let needsNoticeSource = planNotices?.request != nil && planNotices?.ready == false
    guard
      planRefreshThrottle.refreshWhenReturning(at: date) == .full || needsNoticeSource
    else { return }
    await refreshCurrentPlan(dayID: dayID, studentID: studentID)
  }

  public func load(
    date: Date,
    studentID: UUID,
    preloadedPlan: StudentPlanView? = nil
  ) async {
    let plan: StudentPlanView?
    if let preloadedPlan {
      plan = preloadedPlan
    } else {
      plan = try? await plans.fetchCurrentPlan(studentID: studentID)
    }
    let dayID = plan?.days.first {
      PlanCalendarDayIdentity.matches(
        planDate: $0.scheduledDate,
        selectedDate: date,
        selectedCalendar: calendar
      )
    }?.id
    await load(dayID: dayID, studentID: studentID, preloadedPlan: plan)
  }

  func reconcileCoachRPE(
    using reconciler: E1RMCoachRPEReconciler,
    studentID: UUID
  ) async -> E1RMCoachRPEReconciler.Result? {
    try? await reconciler.reconcile(studentID: studentID)
  }

  private func loadRepositoryPlan(
    dayID: UUID?,
    studentID: UUID,
    generation: Int,
    recordingGeneration: Int,
    isInitialLoad: Bool
  ) async {
    do {
      async let profile = fetchOnboardingProfile(studentID: studentID)
      let source = try await WorkoutPlanLoad.read(
        from: plans, studentID: studentID, allowCache: true)
      let fetchedPlan = source.plan
      let loadedProfile = await profile
      guard canApplyLoad(generation, recordingGeneration: recordingGeneration) else {
        return
      }
      let plan: StudentPlanView?
      if let existing = planProjection, let fetchedPlan, existing.cycleID != fetchedPlan.cycleID {
        plan = existing
      } else {
        plan = fetchedPlan
      }
      onboardingProfile = loadedProfile
      if try await applyPlan(
        plan, dayID: dayID, studentID: studentID, generation: generation,
        recordingGeneration: recordingGeneration), plan?.cycleID == fetchedPlan?.cycleID
      {
        await receivePlanNotices(source, studentID: studentID)
      }
    } catch {
      handleLoadError(
        error,
        isInitialLoad: isInitialLoad,
        generation: generation,
        recordingGeneration: recordingGeneration
      )
    }
  }

  private func loadHandedOffPlan(
    _ preloadedPlan: StudentPlanView,
    dayID: UUID?,
    studentID: UUID,
    generation: Int,
    recordingGeneration: Int
  ) async {
    let isInitialLoad = state == .loading
    async let refreshedPlanTask = WorkoutPlanLoad.read(from: plans, studentID: studentID)
    async let profileTask = fetchOnboardingProfile(studentID: studentID)

    // A live onboarding reader is required for registered-1RM percentage
    // resolution and stance-aware family matching, so establish it before
    // projecting the handoff. Demo/test handoffs without a reader retain the
    // existing immediate-render behavior.
    if onboarding != nil {
      onboardingProfile = await profileTask
    }

    do {
      try await applyPlan(
        preloadedPlan,
        dayID: dayID,
        studentID: studentID,
        generation: generation,
        recordingGeneration: recordingGeneration
      )
    } catch {
      handleLoadError(
        error,
        isInitialLoad: isInitialLoad,
        generation: generation,
        recordingGeneration: recordingGeneration
      )
      return
    }

    let profile = await profileTask
    guard canApplyLoad(generation, recordingGeneration: recordingGeneration) else {
      return
    }
    onboardingProfile = profile

    do {
      let source = try await refreshedPlanTask
      guard canApplyLoad(generation, recordingGeneration: recordingGeneration) else { return }
      if source.plan != preloadedPlan {
        guard
          try await applyPlan(
            source.plan, dayID: dayID, studentID: studentID, generation: generation,
            recordingGeneration: recordingGeneration, onlyIfChanged: true)
        else { return }
      }
      await receivePlanNotices(source, studentID: studentID)
    } catch {
      // The handed-off snapshot is already usable. A best-effort refresh must
      // not replace it with loading or error UI.
    }
  }

  // Never switch to stale open rows, even if another cycle has a cached snapshot.
  private func canPresent(_ snapshot: LoadedDaySnapshot?) -> Bool {
    guard let snapshot, !snapshot.results.isAuthoritative else { return true }
    return currentDay?.id == snapshot.day.id || !unconfirmedSettledDays.contains(snapshot.day.id)
  }

  private func matchesDisplayedCycle(_ plan: StudentPlanView?) -> Bool {
    guard let plan, let existing = planProjection else { return true }
    return existing.cycleID == plan.cycleID
  }

  private func canApplySelection(_ generation: Int, recording: Int) -> Bool {
    guard canApplyLoad(generation, recordingGeneration: recording) else { return false }
    guard skipSession.draft == nil, !tracksDaySkip || interactionAtLoad == planInteractionRevision
    else {
      needsSkipRefresh = true
      return false
    }
    return true
  }

  @discardableResult
  private func applyPlan(
    _ plan: StudentPlanView?,
    dayID: UUID?,
    studentID: UUID,
    generation: Int,
    recordingGeneration: Int,
    onlyIfChanged: Bool = false,
    allowsCycleChange: Bool = false,
    isSafe: () -> Bool = { true }
  ) async throws -> Bool {
    guard isSafe(), canApplySelection(generation, recording: recordingGeneration),
      allowsCycleChange || matchesDisplayedCycle(plan)
    else { return false }
    // A best-effort refresh (onlyIfChanged) must never degrade a usable day:
    // an empty result keeps the visible workout and any in-progress input,
    // whether the student is still editing (.loaded) or already recording.
    guard let loadedPlan = plan else {
      if onlyIfChanged, keepsCurrentWorkoutOnEmptyRefresh { return false }
      showNoPlan(nil, planContext: nil)
      return true
    }

    let revision = weekDateRevisionAtLoad
    let activePlan = resolvingLocalSkips(in: loadedPlan)
    let approval = newlyApproved(in: activePlan)
    let usesDefaultDay = dayID == nil || approval != nil
    let selection = try await resolveSelection(
      in: activePlan, dayID: usesDefaultDay ? nil : dayID, studentID: studentID)
    let dayID = selection.dayID
    let snapshot = try await loadDaySnapshot(
      from: selection.plan, dayID: dayID, studentID: studentID,
      recheckHistory: onlyIfChanged || usesDefaultDay)
    try Task.checkCancellation()
    guard isSafe(), canApplySelection(generation, recording: recordingGeneration),
      canPresent(snapshot)
    else { return false }
    let updatedPlan =
      weekDates?.writes.applying(to: selection.plan, since: revision) ?? selection.plan
    let plan = projectingDeferredCompletions(
      in: updatedPlan, reloaded: snapshot?.results.isAuthoritative == true)
    if let approval { skipSession.toast = approval }
    let nextPlanContext = Self.planContext(from: plan, selectedDayID: dayID)
    guard var snapshot else {
      if onlyIfChanged, approval == nil, keepsCurrentWorkoutOnEmptyRefresh { return false }
      showNoPlan(plan, planContext: nextPlanContext)
      return true
    }
    if let updated = plan.days.first(where: { $0.id == snapshot.day.id }) {
      snapshot.day = updated
    }
    prepareForWorkoutSelection(dayID: snapshot.day.id, studentID: studentID)
    rememberDefaultDay(usesDefaultDay, selection: selection, activePlan: activePlan)
    let refreshed = present(
      snapshot, in: plan, onlyIfChanged: onlyIfChanged, context: nextPlanContext)
    if !usesDefaultDay { updateSkipDefault(in: plan) }
    // Publish the rows first. The revision guard still prevents an edit during
    // reconciliation from being overwritten by a slow response.
    await reconcileHistory(
      snapshot, plan: plan, studentID: studentID, generation: generation)
    if !refreshed { await repairPendingResults(studentID: studentID) }
    return isSafe() && canApplyLoad(generation, recordingGeneration: recordingGeneration)
  }

  private func repairPendingResults(studentID: UUID) async {
    for id in pendingDerivedRepairs[studentID] ?? [] {
      await repairStudentDerived(setID: id, studentID: studentID)
    }
  }

  private func present(
    _ snapshot: LoadedDaySnapshot, in plan: StudentPlanView, onlyIfChanged: Bool,
    context: TodayWorkoutPlanContext?
  ) -> Bool {
    planProjection = plan
    planDays = plan.days
    displayedLogs = Dictionary(grouping: snapshot.results.logs, by: \.planExerciseID)
    planLogsSnapshot?.noticeHistory = snapshot.ledger?.records
    addedHistorySnapshot = snapshot.ledger?.records ?? addedHistorySnapshot
    defer {
      if snapshot.results.isAuthoritative {
        unconfirmedSettledDays.subtract(plan.days.map(\.id))
      }
    }
    if onlyIfChanged, currentDay?.id == snapshot.day.id,
      applyRefreshedSnapshotIfNeeded(snapshot, planContext: context)
    {
      return true
    }
    updatePlanContextIfNeeded(context)
    apply(snapshot)
    return false
  }

  private func showNoPlan(_ plan: StudentPlanView?, planContext: TodayWorkoutPlanContext?) {
    planProjection = plan
    planDays = plan?.days ?? []
    updatePlanContextIfNeeded(planContext)
    exerciseReferences = [:]
    if plan != nil {
      suggestionE1RMByExercise = [:]
      suggestionE1RMByLift = [:]
      rangeHistory = RangeHistory()
    }
    state = .noPlan
  }

  /// True while the screen shows a workout the student may be working in;
  /// an empty best-effort refresh must not replace it with the no-plan state.
  private var keepsCurrentWorkoutOnEmptyRefresh: Bool {
    switch state {
    case .loaded, .recording, .noPlan:
      true
    case .idle, .loading, .error:
      false
    }
  }

  private func applyRefreshedSnapshotIfNeeded(
    _ snapshot: LoadedDaySnapshot,
    planContext nextPlanContext: TodayWorkoutPlanContext?
  ) -> Bool {
    // A calibration can change while the prescription and unsaved inputs stay identical.
    if currentDay?.id == snapshot.day.id, rangeHistory != snapshot.rangeHistory {
      rangeHistory = snapshot.rangeHistory
    }
    switch state {
    case .recording:
      return true
    case .loaded(let currentDay, let currentDrafts):
      let confirmed =
        snapshot.results.isAuthoritative
        && (unconfirmedSettledDays.contains(currentDay.id)
          || currentDrafts.contains(where: \.isPlanOnlyFill))
      let changedRecords =
        snapshot.results.isAuthoritative && skipConflictDayID == snapshot.day.id
        && snapshot.drafts.filter(\.hasSavedRecord) != currentDrafts.filter(\.hasSavedRecord)
      if snapshot.results.isAuthoritative, skipConflictDayID == snapshot.day.id {
        skipConflictDayID = nil
      }
      guard currentDay != snapshot.day || confirmed || changedRecords else { return true }
      updatePlanContextIfNeeded(nextPlanContext)
      apply(snapshot, preservingEditsFrom: currentDrafts)
      return true
    case .idle, .loading, .noPlan, .error:
      return false
    }
  }

  private func updatePlanContextIfNeeded(_ nextPlanContext: TodayWorkoutPlanContext?) {
    guard planContext != nextPlanContext else { return }
    planContext = nextPlanContext
  }

  private func receivePlanNotices(_ source: WorkoutPlanLoad, studentID: UUID) async {
    guard !Task.isCancelled, let planNotices, planNotices.request?.studentId == studentID,
      source.isFresh, case .loaded = state
    else { return }
    let restored = setSyncQueue?.studentID == studentID ? setSyncQueue?.latestRestoredTraining : nil
    await planNotices.receive(
      source, records: planLogsSnapshot?.noticeHistory, restoredTraining: restored,
      repository: plans)
  }

  private func apply(_ snapshot: LoadedDaySnapshot) {
    if restTimer != nil, currentDay?.id != snapshot.day.id { skipRestTimer() }
    dropReward(unlessFor: snapshot.day.id)
    accessoryPreviousLogs = snapshot.accessoryPreviousLogs
    exerciseReferences = snapshot.references
    suggestionE1RMByExercise = snapshot.suggestionE1RMByExercise
    suggestionE1RMByLift = snapshot.suggestionE1RMByLift
    rangeHistory = snapshot.rangeHistory
    lastWeightByExercise = snapshot.lastWeightByExercise
    state = .loaded(
      plan: snapshot.day, drafts: overlaySyncedDrafts(snapshot.drafts, dayID: snapshot.day.id))
    prefillAllDayAnchors()
    restorePendingCompletion(for: snapshot.day)
  }

  // Offline completions use the same durable wait as videos. A failed request
  // without a wait must stay open. Keep the receipt across a stale in-flight load.
  private func projectingDeferredCompletions(in plan: StudentPlanView, reloaded: Bool = false)
    -> StudentPlanView
  {
    guard let queue = setSyncQueue, queue.studentID == currentStudentID else { return plan }
    let gate = queue.completionGate
    var projection = plan
    for day in plan.days {
      if let wait = gate.videoWait(dayID: day.id) {
        let fills = gate.fill(dayID: day.id) != nil
        deferredCompletions[day.id] = DeferredCompletion(fillsRemaining: fills)
        guard day.completedAt == nil else { continue }
        let source = gate.finishesLater(dayID: day.id) || fills ? "manual" : "auto"
        let local = day.replacingCompletion(completedAt: wait.startedAt, source: source)
        projection = replacingDay(local, in: projection)
      } else if let receipt = deferredCompletions[day.id]?.receipt {
        if reloaded, day.completedAt != nil {
          deferredCompletions[day.id] = nil
        } else if day.completedAt == nil {
          let completed = day.replacingCompletion(
            completedAt: receipt.completedAt, source: receipt.source,
            actualDate: receipt.actualCompletionDate)
          projection = replacingDay(completed, in: projection)
        }
      }
    }
    return projection
  }

  private func restorePendingCompletion(for day: StudentPlanDay) {
    guard let gate = setSyncQueue?.completionGate, gate.studentID == currentStudentID,
      let wait = gate.videoWait(dayID: day.id)
    else { return }
    if currentDay?.id == day.id, let fill = gate.fill(dayID: day.id) {
      displayFilledRows(dayID: day.id, at: wait.startedAt, overrides: fill)
    }
    if day.completedAt == nil, let planProjection {
      let projected = projectingDeferredCompletions(in: planProjection)
      self.planProjection = projected
      planDays = projected.days
      if currentDay?.id == day.id, let localDay = planDays.first(where: { $0.id == day.id }) {
        replaceCurrentDay(localDay)
      }
    }
  }

  /// A reward left over from another day stays hidden but would still block the page.
  private func dropReward(unlessFor dayID: UUID) {
    if let completionDayID, completionDayID != dayID { completionPhase = nil }
  }

  private func apply(
    _ snapshot: LoadedDaySnapshot,
    preservingEditsFrom currentDrafts: [SetRowDraft]
  ) {
    dropReward(unlessFor: snapshot.day.id)
    let currentByIdentity = Dictionary(
      uniqueKeysWithValues: currentDrafts.map { (draftIdentity(for: $0), $0) }
    )
    let mergedDrafts = snapshot.drafts.map { refreshedDraft in
      let identity = draftIdentity(for: refreshedDraft)
      guard let currentDraft = currentByIdentity[identity],
        let editedFields = editedDraftFields[identity]
      else { return refreshedDraft }
      var mergedDraft = refreshedDraft
      if editedFields.contains(.weight) {
        mergedDraft.actualWeight = currentDraft.actualWeight
        mergedDraft.isHistoryWeightPrefill = false
      }
      if editedFields.contains(.reps) {
        mergedDraft.actualReps = currentDraft.actualReps
      }
      if editedFields.contains(.rpe) {
        mergedDraft.isRPEPlaceholder = currentDraft.isRPEPlaceholder
        mergedDraft.actualRPE = currentDraft.actualRPE
        mergedDraft.actualRIR = currentDraft.actualRIR
      }
      return mergedDraft
    }
    accessoryPreviousLogs = snapshot.accessoryPreviousLogs
    exerciseReferences = snapshot.references
    suggestionE1RMByExercise = snapshot.suggestionE1RMByExercise
    suggestionE1RMByLift = snapshot.suggestionE1RMByLift
    rangeHistory = snapshot.rangeHistory
    lastWeightByExercise = snapshot.lastWeightByExercise
    state = .loaded(
      plan: snapshot.day, drafts: overlaySyncedDrafts(mergedDrafts, dayID: snapshot.day.id))
    prefillAllDayAnchors()
    restorePendingCompletion(for: snapshot.day)
  }

  private func handleLoadError(
    _ error: any Error,
    isInitialLoad: Bool,
    generation: Int,
    recordingGeneration: Int
  ) {
    guard canApplyLoad(generation, recordingGeneration: recordingGeneration) else {
      return
    }
    if error.isTaskCancellation {
      if isInitialLoad { state = .idle }
    } else if case .loaded = state {
      return
    } else if case .recording = state {
      return
    } else {
      state = .error(Self.loadErrorMessage(for: error))
    }
  }

  /// Going offline must not drop the unit and registered 1RMs already on screen.
  private func fetchOnboardingProfile(studentID: UUID) async -> OnboardingProfile? {
    do {
      return try await onboarding?.fetchProfile(studentId: studentID)
    } catch {
      return onboardingProfile?.userId == studentID ? onboardingProfile : nil
    }
  }

  private static func readHistory<Value: Sendable>(
    _ read: () async throws -> Value
  ) async throws -> Value? {
    do {
      return try await read()
    } catch {
      if error.isTaskCancellation { throw error }
      return nil
    }
  }

  private static func fetchHistoryLogs(
    from logs: any StudentTrainingLogRepository,
    studentID: UUID,
    before date: Date
  ) async throws -> [StudentSetLog] {
    try await readHistory {
      try await logs.fetchLogs(studentID: studentID, in: lastWeightHistoryRange(before: date))
    } ?? []
  }

  private func lastRecords(
    in plan: StudentPlanView, byExercise: [UUID: [StudentSetLog]]
  ) -> [UUID: Date] {
    var latest: [UUID: Date] = [:]
    for day in plan.days {
      let planned = day.exercises.compactMap { byExercise[$0.id]?.map(\.loggedAt).max() }.max()
      let added = addedLogs.lazy.filter { $0.planDayID == day.id }.map(\.loggedAt).max()
      latest[day.id] = [planned, added].compactMap { $0 }.max()
    }
    return latest
  }

  private func updateSkipDefault(in plan: StudentPlanView) {
    guard !browsingPastPlan, !isPreviewingPlan,
      plan.daySkipEnabled || plan.days.contains(where: { $0.skip != nil })
    else { return }
    defaultDayID =
      StudentPlanSequence.defaultDay(
        in: [plan], lastRecordedAt: lastRecords(in: plan, byExercise: displayedLogs),
        now: now(), calendar: calendar)?.day.id
  }

  private func rememberDefaultDay(
    _ usesDefaultDay: Bool, selection: (plan: StudentPlanView, dayID: UUID?),
    activePlan: StudentPlanView
  ) {
    if usesDefaultDay { defaultDayID = selection.dayID }
    if selection.plan.cycleID != activePlan.cycleID { handoffCurrentPlan = activePlan }
  }

  private func resolveSelection(in plan: StudentPlanView, dayID: UUID?, studentID: UUID)
    async throws -> (plan: StudentPlanView, dayID: UUID?)
  {
    invalidateCachedFillResults(in: plan)
    invalidateNewlyCompletedDays(in: plan)
    if let dayID, !plan.days.contains(where: { $0.skip != nil }) { return (plan, dayID) }
    let entries = plan.handoff?.plans ?? []
    var upcoming = entries.drop { $0.id != plan.cycleID }.dropFirst().filter {
      $0.totalTrainingDays > 0
    }.makeIterator()
    let instant = now()
    var candidate = plan
    var fallback: (StudentPlanView, UUID?) = (plan, nil)
    while true {
      let records = try await planLogs(for: candidate, studentID: studentID).logs
      let latest = lastRecords(
        in: candidate,
        byExercise: Dictionary(
          grouping: records, by: \.planExerciseID))
      if candidate.days.contains(where: { $0.skip != nil }) {
        candidate = candidate.updatingDates { day in
          var day = day
          if latest[day.id] != nil || self.hasQueuedSet(day.id) { day.skip = nil }
          return day
        }
      }
      if let dayID { return (candidate, dayID) }
      if let choice = StudentPlanSequence.defaultDay(
        in: [candidate], lastRecordedAt: latest, now: instant, calendar: calendar)
      {
        if !choice.isFallback { return (candidate, choice.day.id) }
        fallback = (candidate, choice.day.id)
      }
      guard let entry = upcoming.next(),
        var next = try? await plans.fetchPlan(id: entry.id, studentID: studentID)
      else { return fallback }
      next.handoff = plan.handoff
      candidate = next
    }
  }

  private func loadDaySnapshot(
    from plan: StudentPlanView,
    dayID: UUID?,
    studentID: UUID, recheckHistory: Bool
  ) async throws -> LoadedDaySnapshot? {
    let results = try await planLogs(for: plan, studentID: studentID)
    let existingLogs = results.logs
    if recheckHistory { planLogsSnapshot?.lastReconciliation = nil }
    if !hasLoadedExerciseCatalog {
      if exerciseCatalog.isEmpty {
        exerciseCatalog = plan.days.flatMap(\.exercises).map(\.exercise)
      }
      await loadExerciseCatalog(fallbackDays: plan.days)
    }
    guard let dayID, let day = loadDay(from: plan, dayID: dayID) else { return nil }
    async let referenceSnapshotTask = Self.readHistory {
      try await self.exerciseReferenceSnapshot(for: day, studentID: studentID)
    }
    // Best-effort: the last-weight fill must never fail the day load.
    async let historyLogsTask = Self.fetchHistoryLogs(
      from: logs, studentID: studentID, before: day.scheduledDate)
    async let suggestions = historyWeightSuggestions(studentID: studentID, dayID: day.id)
    async let historyRefresh = historyForReconciliation(dayID: day.id, studentID: studentID)
    let (referenceSnapshot, historyLogs, ledger) = try await (
      referenceSnapshotTask, historyLogsTask, historyRefresh
    )
    let matchingSuggestions = await suggestions
    let accessoryHistory = AccessoryWeightHistory.previous(
      logs: ledger?.records.planned ?? addedHistorySnapshot?.planned ?? historyLogs,
      day: day, studentID: studentID,
      now: now(), planExerciseToExercise: Self.planExerciseMap(plan: plan, day: day))
    let drafts = restoredStudentDrafts(
      day: day,
      planned: Self.makeDrafts(
        for: day, existingLogs: existingLogs, suggestions: matchingSuggestions,
        historyWeightPrefillEnabled: historyWeightPrefillEnabled,
        accessoryHistory: accessoryHistory,
        onboardingProfile: onboardingProfile))
    return LoadedDaySnapshot(
      rangeHistory: try await loadRangeHistory(
        day: day, rows: drafts, days: plan.days,
        records: rangeRecords(existingLogs + historyLogs, ledger: ledger?.records),
        studentID: studentID),
      results: results, day: day, ledger: ledger, drafts: drafts,
      accessoryPreviousLogs: AccessoryHistory.previousSessions(
        logs: historyLogs, day: day,
        planExerciseToExercise: Self.planExerciseMap(plan: plan, day: day)),
      references: referenceSnapshot?.references ?? [:],
      suggestionE1RMByExercise: referenceSnapshot?.suggestionE1RMByExercise ?? [:],
      suggestionE1RMByLift: try await percentageLiftHistory(for: day, studentID: studentID),
      lastWeightByExercise: Self.lastWeights(
        from: historyLogs,
        planExerciseToExercise: Self.planExerciseMap(plan: plan, day: day)
      )
    )
  }

  /// A quick day switch skips the ledger; the last one still holds the coach's calibrations.
  private func rangeRecords(_ planned: [StudentSetLog], ledger: StudentWorkoutLogs?)
    -> StudentWorkoutLogs
  {
    let isCurrent = planLogsSnapshot?.lastReconciliation?.generation == recordingGeneration
    let full = ledger ?? (isCurrent ? addedHistorySnapshot : nil)
    return StudentWorkoutLogs(
      planned: planned + (full?.planned ?? []), added: addedLogs + (full?.added ?? []))
  }

  private func historyWeightSuggestions(studentID: UUID, dayID: UUID) async
    -> [SetWeightSuggestionRecord]
  {
    guard historyWeightPrefillEnabled else { return [] }
    return (try? await plans.weightSuggestions(studentID: studentID, dayID: dayID)) ?? []
  }

  private func historyForReconciliation(dayID: UUID, studentID: UUID) async throws
    -> StudentAddedLedgerRepair.SourceSnapshot?
  {
    guard let repository = logs as? any StudentAddedLogRepository else { return nil }
    if let last = planLogsSnapshot?.lastReconciliation,
      let currentDay, currentDay.id != dayID, last.generation == recordingGeneration,
      (0..<60).contains(now().timeIntervalSince(last.date)),
      pendingDerivedRepairs[studentID]?.isEmpty != false
    {
      return nil
    }
    do {
      let revision = try await e1rmRepo.historySnapshot(
        studentId: studentID, exerciseIds: []
      ).revision
      let history = try await repository.fetchAllLogs(
        studentID: studentID, in: Date(timeIntervalSince1970: 0)...now())
      return .init(records: history, revision: revision)
    } catch {
      if error.isTaskCancellation { throw error }
      return nil
    }
  }

  private func reconcileHistory(
    _ snapshot: LoadedDaySnapshot, plan: StudentPlanView, studentID: UUID, generation: Int
  ) async {
    guard let source = snapshot.ledger else { return }
    planLogsSnapshot?.lastReconciliation = nil
    // A refresh can land on a partial count. The next load reconciles the final one.
    guard editingFailure == nil, heldResults.isEmpty else { return }
    guard hasLoadedExerciseCatalog, source.records.isAuthoritative,
      source.records.isCompleteLedger
    else { return }
    let recording = recordingGeneration
    do {
      try await StudentAddedLedgerRepair.reconcile(
        source: source, studentID: studentID, days: plan.days, catalog: exerciseCatalog,
        profile: onboardingProfile, repository: e1rmRepo)
      guard canApplyLoad(generation, recordingGeneration: recording),
        currentStudentID == studentID, planLogsSnapshot?.cycleID == plan.cycleID
      else { return }
      planLogsSnapshot?.lastReconciliation = (recording, now())
      // Repair can add or remove points after the rows were first published.
      let repaired = try await loadRangeHistory(
        day: snapshot.day, rows: snapshot.drafts, days: plan.days, records: source.records,
        studentID: studentID)
      guard canApplyLoad(generation, recordingGeneration: recording),
        currentStudentID == studentID, currentDay?.id == snapshot.day.id,
        rangeHistory != repaired
      else { return }
      rangeHistory = repaired
    } catch {
      // Keep display history. The next load retries with a fresh source and revision.
    }
  }

  private func loadDay(
    from plan: StudentPlanView?,
    dayID: UUID?
  ) -> StudentPlanDay? {
    guard let plan else { return nil }
    if let dayID, let day = plan.days.first(where: { $0.id == dayID }) {
      return day
    }
    let sequence = StudentPlanSequence(days: plan.days)
    return sequence.cursorDay ?? sequence.orderedDays.last
  }

  public func updateWeight(rowIndex: Int, weight: Decimal?) {
    guard !pastDayIsReadOnly else { return }
    mutateDraft(rowIndex: rowIndex, editedField: .weight) {
      $0.actualWeight = weight
      if $0.prescribed.tracksAutomaticWeight { $0.allDayOriginalWeight = nil }
      $0.isHistoryWeightPrefill = false
    }
  }

  public func updateReps(rowIndex: Int, reps: Int?) {
    guard !pastDayIsReadOnly else { return }
    mutateDraft(rowIndex: rowIndex, editedField: .reps) { $0.actualReps = reps }
  }

  public func updateRPE(rowIndex: Int, rpe: Decimal?) {
    guard !pastDayIsReadOnly else { return }
    updateEffort(rowIndex: rowIndex, rpe: rpe, rir: nil)
  }

  func updateEffort(rowIndex: Int, rpe: Decimal?, rir: Int?, isPlaceholder: Bool = false) {
    guard !pastDayIsReadOnly else { return }
    mutateDraft(rowIndex: rowIndex, editedField: .rpe) {
      $0.actualRPE = rpe
      $0.isRPEPlaceholder = isPlaceholder && rpe != nil ? true : nil
      $0.actualRIR = rir
    }
  }

  public func toggleComplete(rowIndex: Int) async {
    guard !pastDayIsReadOnly else { return }
    guard case .loaded(_, let drafts) = state, drafts.indices.contains(rowIndex) else {
      return
    }
    _ = await persist(rowIndex: rowIndex, completed: !drafts[rowIndex].completed)
  }

  func cycleSetResult(id: UUID, keypad: WorkoutKeypadSession? = nil) async {
    guard let day = currentDay, let rows = currentDrafts,
      let index = rows.firstIndex(where: { $0.id == id }), !allDayWriting
    else { return }
    let row = rows[index]
    guard row.canCycleResult else { return }
    let operation = telemetry.operation("single", day: day.id)
    let failed = row.completed && !row.failed && !row.needsTrainingResult
    if row.failed, row.prescribed.isFailure, keypad?.current?.rowID == id { keypad?.dismiss() }
    let saved = await persist(
      rowIndex: index, completed: !row.failed, failed: failed, keypad: keypad)
    telemetry.finish(operation, affected: saved ? 1 : 0)
    guard saved else { return }
    if failed {
      inlineWarningFeedback += 1
    } else if !row.failed {
      inlineCompletionFeedback += 1
      if row.needsTrainingResult, currentDay?.id == day.id,
        !allPrescribedSetsRecorded, row.prescribed.setType != .warmup
      {
        restRing.start(
          seconds: restSeconds(for: row), exercise: row.displayExerciseName, triggeredBy: row)
      }
    } else {
      restRing.end(ifTriggeredBy: id)
    }
    telemetry.result(
      row, operation: operation, outcome: row.failed ? "cleared" : failed ? "failed" : "completed")
  }

  @discardableResult
  public func commitSet(rowIndex: Int, failed: Bool = false) async -> Bool {
    guard !pastDayIsReadOnly else { return false }
    return await persist(rowIndex: rowIndex, completed: true, failed: failed)
  }

  @discardableResult
  func saveAccessoryRow(_ row: AccessoryRow) async -> Bool {
    guard !pastDayIsReadOnly else { return false }
    if setSyncQueue != nil { return await performAccessoryWrite(row, startsRestTimer: true) }
    guard accessorySavingIDs.isEmpty, !accessoryBatchInFlight else { return false }
    accessorySavingIDs.insert(row.id)
    defer { accessorySavingIDs.remove(row.id) }
    return await performAccessoryWrite(row, startsRestTimer: true)
  }

  func completeAccessoryRows(_ rows: [AccessoryRow]) async -> AccessoryBatchResult {
    guard !pastDayIsReadOnly else {
      return AccessoryBatchResult(written: 0, skipped: rows.count, failed: true)
    }
    let selection = AccessoryRow.selection(rows)
    guard accessorySavingIDs.isEmpty, !accessoryBatchInFlight else {
      return AccessoryBatchResult(written: 0, skipped: selection.skipped.count, failed: true)
    }
    if setSyncQueue == nil { accessoryBatchInFlight = true }
    defer {
      accessoryBatchInFlight = false
      accessorySavingIDs = []
    }
    var written = 0
    for row in selection.writable {
      if setSyncQueue == nil { accessorySavingIDs = [row.id] }
      guard await performAccessoryWrite(row, startsRestTimer: false) else {
        return AccessoryBatchResult(
          written: written, skipped: selection.skipped.count, failed: true)
      }
      written += 1
    }
    return AccessoryBatchResult(written: written, skipped: selection.skipped.count, failed: false)
  }

  private func performAccessoryWrite(_ row: AccessoryRow, startsRestTimer: Bool) async -> Bool {
    guard case .loaded(let plan, let drafts) = state,
      let index = drafts.firstIndex(where: { $0.id == row.id }),
      canWrite(plan, row: drafts[index]),
      drafts[index].isAccessory || drafts[index].isStudentAdded
        || drafts[index].prescribed.hasUnspecifiedLoad,
      drafts[index] == row.draft
    else { return false }
    guard
      !row.isCancellation || row.draft.isStudentAdded || accessoryVideosLoaded
        || (setSyncQueue != nil && row.draft.loggedSetID == nil)
    else {
      actionErrorMessage = StudentStrings.localized(.dashboardView004)
      return false
    }
    if row.isCancellation && row.hasVideo {
      actionErrorMessage = StudentStrings.localized(.accessoryVideoWarning)
      return false
    }
    guard row.isCancellation || row.isWritable else { return false }
    let original = drafts[index]
    if !row.isCancellation {
      let preservesWeight =
        row.input.weight == row.initialInput.weight
        && !row.isBodyweight
      let originalWeight =
        !original.hasSavedRecord && !original.isExtra && !original.isStudentAdded
        ? original.prescribed.weightKg : original.actualWeight
      updateWeight(rowIndex: index, weight: preservesWeight ? originalWeight : row.weightKg)
      updateReps(rowIndex: index, reps: row.reps)
      updateEffort(rowIndex: index, rpe: row.rpe, rir: row.rir)
    }
    if startsRestTimer && !row.isCancellation { inlineCompletionFeedback += 1 }
    if original.isStudentAdded {
      return await persistAdded(rowIndex: index, completed: !row.isCancellation)
    }
    let result = await persist(
      rowIndex: index, completed: !row.isCancellation, failed: false,
      startsRestTimer: startsRestTimer)
    if !result, currentDrafts?.indices.contains(index) == true,
      currentDrafts?[index].id == original.id
    {
      updateWeight(rowIndex: index, weight: original.actualWeight)
      updateReps(rowIndex: index, reps: original.actualReps)
      updateEffort(
        rowIndex: index, rpe: original.actualRPE, rir: original.actualRIR,
        isPlaceholder: original.isRPEPlaceholder == true)
    }
    return result
  }

  private func filledSetID(for row: SetRowDraft) async -> UUID? {
    guard let day = currentDay, let plan = planProjection, let student = currentStudentID,
      setSyncQueue?.completionGate.pendingDays.contains(day.id) != true
    else { return nil }
    let records = try? await planLogs(for: plan, studentID: student).logs
    return records?.first {
      $0.planExerciseID == row.planExerciseID && $0.setIndex == row.prescribed.setIndex
    }?.id
  }

  public func ensureLoggedSetID(rowIndex: Int) async -> UUID? {
    guard let drafts = currentDrafts, drafts.indices.contains(rowIndex),
      canWriteRow(drafts[rowIndex])
    else {
      return nil
    }
    if let loggedSetID = drafts[rowIndex].loggedSetID {
      return loggedSetID
    }
    if drafts[rowIndex].filledBy != nil {
      return await filledSetID(for: drafts[rowIndex])
    }
    if let setSyncQueue {
      let draft = drafts[rowIndex]
      guard setSyncQueue.records.contains(where: { $0.draft.id == draft.id && $0.isPending }) else {
        _ = enqueueSet(
          rowIndex: rowIndex, completed: draft.completed, failed: draft.failed,
          startsRestTimer: false)
        return nil
      }
      // #403 retains the video before resolving; no second save or network wait.
      return nil
    }
    let targetID = drafts[rowIndex].id
    let generation = loadGeneration
    let previous = pendingPersist
    // Reserve a place in the same queue as set saves. Re-read after the prior
    // save so resolving an ID cannot overwrite its completed/failed flags.
    let task = Task { [weak self] in
      _ = await previous?.value
      guard let self, self.isCurrentLoad(generation),
        let current = self.currentDrafts,
        let index = current.firstIndex(where: { $0.id == targetID })
      else { return false }
      let draft = current[index]
      if draft.loggedSetID != nil { return true }
      return await self.performPersist(
        rowIndex: index, completed: draft.completed, failed: draft.failed,
        generation: generation, startsRestTimer: true)
    }
    pendingPersist = task
    guard await task.value, isCurrentLoad(generation) else {
      return nil
    }
    return currentDrafts?.first(where: { $0.id == targetID })?.loggedSetID
  }

  func videoRowIndex(draftID: UUID, trainingDate: Date) -> Int? {
    guard currentDay?.scheduledDate == trainingDate else { return nil }
    return currentDrafts?.firstIndex { $0.id == draftID }
  }

  func videoSetLogID(
    draftID: UUID, trainingDate: Date, slot: VideoAttachment.SetSlot? = nil
  ) -> UUID? {
    guard currentDay?.scheduledDate == trainingDate else { return nil }
    return currentDrafts?.first {
      $0.id == draftID || (slot != nil && $0.pendingVideoSlot == slot)
    }?.loggedSetID
  }

  func resolveVideoSetLogID(draftID: UUID, trainingDate: Date) async -> UUID? {
    guard let index = videoRowIndex(draftID: draftID, trainingDate: trainingDate) else {
      return nil
    }
    return await ensureLoggedSetID(rowIndex: index)
  }

  public func clearActionError() {
    actionErrorMessage = nil
    setSyncQueue?.presentVideoRemovalRefusal()
  }

  private func retriesLater(_ dayID: UUID) -> Bool {
    retryLaterDayID == dayID || setSyncQueue?.completionGate.finishesLater(dayID: dayID) == true
  }

  @discardableResult
  private func discardFinishLater(_ dayID: UUID) -> Bool {
    do {
      try setSyncQueue?.completionGate.discardFinishLater(dayID: dayID)
      if retryLaterDayID == dayID { retryLaterDayID = nil }
      return true
    } catch {
      actionErrorMessage = Self.recordingErrorMessage(for: error)
      return false
    }
  }

  public func completeCurrentDay() async -> Bool {
    await completeCurrentDay(later: currentDay.map { retriesLater($0.id) } ?? false)
  }

  private func completeCurrentDay(later: Bool) async -> Bool {
    guard !pastDayIsReadOnly, let day = currentDay, day.completedAt == nil, !allDayWriting,
      !isCompletionMutationInFlight
    else { return false }
    allDayWriting = true
    defer { allDayWriting = false }
    restRing.completeToday()
    cancelExerciseAdvance()
    if later {
      guard TrainingSetProgress(currentDrafts ?? []).done > 0 else { return false }
      return await completeDay(day, presentsCelebration: true, later: true)
    }
    for row in (currentDrafts ?? []) where row.incompleteWarmup && !row.hasSavedRecord {
      guard await removeStudentRow(id: row.id) else { return false }
    }
    // Extra sets and student-added exercises have no prescription to fill on the server.
    for row in completionWrites where row.isExtra || row.isStudentAdded {
      guard let index = currentDrafts?.firstIndex(where: { $0.id == row.id }),
        await saveAllDayRow(rowIndex: index, completed: true)
      else { return false }
    }
    let original = currentDrafts ?? []
    let remaining = completionWrites.filter { !$0.isStudentAdded && !$0.isExtra }
    let hadResults = original.contains {
      !$0.isExtra && !$0.isStudentAdded && !$0.needsTrainingResult
    }
    let operation = telemetry.operation(hadResults ? "partial_all" : "all", day: day.id)
    let fill = completionWrites.filter { row in
      !row.isExtra && !row.isStudentAdded
        && (row.prescribed.isFailure || editedDraftFields[draftIdentity(for: row)] != nil
          || row.hasSavedRecord || row.actualWeight != row.prescribed.weightKg)
    }.map { row in
      DayCompletionFill(
        planExerciseID: row.planExerciseID, setIndex: row.prescribed.setIndex,
        weightKg: row.actualWeight,
        reps: row.prescribed.isFailure ? row.logReps : row.actualReps ?? row.prescribed.reps ?? 0,
        rpe: row.actualRPE)
    }
    let success = await completeDay(day, presentsCelebration: true, fill: fill)
    telemetry.finish(operation, affected: success ? remaining.count : 0)
    if success {
      for row in remaining { telemetry.result(row, operation: operation, outcome: "completed") }
    }
    return success
  }

  private var allPrescribedSetsRecorded: Bool {
    guard let rows = currentDrafts else { return false }
    let progress = TrainingSetProgress(rows)
    return progress.total > 0 && progress.remaining == 0
  }

  private func finishIfAllRecorded(dayID: UUID, afterBatch: Bool = false) async {
    guard !allDayWriting || afterBatch, !isCompletionMutationInFlight,
      let day = currentDay, day.id == dayID, let studentID = currentStudentID
    else { return }
    if day.completedAt == nil, allPrescribedSetsRecorded {
      cancelExerciseAdvance()
      collapseCompletedExercise(dayID)
      restRing.completeToday()
      _ = await completeDay(day, presentsCelebration: true, later: retriesLater(day.id))
    }
    // The server can complete the day with the last write. Check locally before fetching
    // that completion so it cannot suppress the reward. Queued writes refresh on receipt.
    // Catching up on a finished day changes nothing about its completion.
    if setSyncQueue == nil, day.completedAt == nil {
      await refreshCompletion(for: dayID, studentID: studentID)
    }
  }

  /// Completes a specific day. Quick-log passes the day it wrote sets for, so
  /// a refresh that moves `currentDay` mid-flight can never complete another.
  private func completeDay(
    _ day: StudentPlanDay, presentsCelebration: Bool = false, fill: [DayCompletionFill]? = nil,
    later: Bool = false
  ) async -> Bool {
    guard !isCompletionMutationInFlight, let studentID = currentStudentID else { return false }
    isCompletionMutationInFlight = true
    defer { isCompletionMutationInFlight = false }
    actionErrorMessage = nil
    let binding = planNotices?.request?.id
    let requestedAt = now()
    guard presentsCelebration else {
      return await performDayCompletion(
        day, studentID: studentID, presentsCelebration: false, fill: nil)
    }
    retryLaterDayID = later ? day.id : nil
    guard await prepareSetSyncCompletion(dayID: day.id, fill: fill, later: later) else {
      return false
    }
    // Show exactly the overrides persisted for this submission.
    let fill = setSyncQueue.map { $0.completionGate.fill(dayID: day.id) } ?? fill
    let originalRows = currentDrafts
    if let fill { displayFilledRows(dayID: day.id, at: requestedAt, overrides: fill) }
    do {
      if try await deferForPendingDelivery(day, at: requestedAt) {
        retryLaterDayID = nil
        planNotices?.acceptAll(studentID: studentID, binding: binding)
        requestCelebration(for: day.id)
        return true
      }
    } catch {
      if let originalRows, currentDay?.id == day.id {
        restoreUnconfirmedFill(day: day, originals: originalRows)
      }
      actionErrorMessage = Self.recordingErrorMessage(for: error)
      return false
    }
    isCompletionSending = true
    presentCompletion(
      for: day, at: requestedAt, source: later || fill != nil ? "manual" : "auto")
    let succeeded = await performDayCompletion(
      day, studentID: studentID, presentsCelebration: presentsCelebration, fill: fill)
    if succeeded {
      retryLaterDayID = nil
      planNotices?.acceptAll(studentID: studentID, binding: binding)
    }
    if !succeeded, fill != nil, let originalRows, currentDay?.id == day.id {
      restoreUnconfirmedFill(day: day, originals: originalRows)
    }
    return succeeded
  }

  private func collapseCompletedExercise(_ dayID: UUID) {
    if automaticRepsRow == nil { allDayExpansion[dayID] = nil }
  }

  private func requestCelebration(for dayID: UUID) {
    guard currentDay?.id == dayID else { return }
    completionDayID = dayID
    if automaticRepsRow == nil { completionPhase = .celebration }
  }

  private func presentCompletion(for day: StudentPlanDay, at date: Date, source: String) {
    guard currentDay?.id == day.id else { return }
    requestCelebration(for: day.id)
    replaceCurrentDay(
      day.replacingCompletion(completedAt: date, source: source), updatesPlanDays: false)
  }

  private func deferForPendingDelivery(_ day: StudentPlanDay, at date: Date) async throws -> Bool {
    guard let queue = setSyncQueue else { return false }
    if queue.pendingCount(dayID: day.id) > 0 { return deferCompletionUntilOnline(day) }
    guard
      try await queue.videoCompletion?.deferIfNeeded(
        dayID: day.id, trainingDate: day.scheduledDate, startedAt: date,
        scope: currentDay?.id == day.id ? currentDrafts.map(WorkoutVideoScope.init) : nil) == true
    else { return false }
    restorePendingCompletion(for: day)
    return true
  }

  private func restoreUnconfirmedFill(day: StudentPlanDay, originals: [SetRowDraft]) {
    guard case .loaded(_, var drafts) = state else { return }
    for index in drafts.indices where drafts[index].filledBy == "hold" {
      if let original = originals.first(where: { $0.id == drafts[index].id }) {
        drafts[index] = original
      }
    }
    state = .loaded(plan: day, drafts: drafts)
  }

  private func displayFilledRows(dayID: UUID, at date: Date, overrides: [DayCompletionFill]) {
    guard case .loaded(let day, var drafts) = state, day.id == dayID else { return }
    for index in drafts.indices
    where !drafts[index].isExtra && !drafts[index].isStudentAdded
      && !drafts[index].completed && !drafts[index].failed
    {
      if let value = overrides.first(where: {
        $0.planExerciseID == drafts[index].planExerciseID
          && $0.setIndex == drafts[index].prescribed.setIndex
      }) {
        drafts[index].actualWeight = value.weightKg.flatMap { Decimal(string: $0) }
        drafts[index].actualReps = drafts[index].prescribed.keptReps(value.reps)
        drafts[index].actualRPE = value.rpe.flatMap { Decimal(string: $0) }
      }
      drafts[index].completed = true
      drafts[index].assumed = true
      drafts[index].filledBy = "hold"
      drafts[index].recordedAt = date
    }
    exerciseChecks[dayID] = nil
    state = .loaded(plan: day, drafts: drafts)
  }

  private func clearFilledRows(dayID: UUID) {
    guard case .loaded(let day, var drafts) = state, day.id == dayID else { return }
    // A hold may have superseded an unfinished receipt without another plan read.
    // Mark every row as saved so receipts kept for plan-only fills go too.
    let saved = drafts.map { row in
      var row = row
      row.recordedAt = row.recordedAt ?? now()
      return row
    }
    _ = setSyncQueue?.overlay(dayID: dayID, drafts: saved)
    for index in drafts.indices where drafts[index].filledBy != nil {
      let prescription = drafts[index].prescribed
      drafts[index].actualWeight = drafts[index].allDayComparisonWeight
      drafts[index].actualReps = prescription.initialReps()
      drafts[index].actualRPE = prescription.initialRPE
      drafts[index].actualRIR = prescription.initialRIR
      editedDraftFields.removeValue(forKey: draftIdentity(for: drafts[index]))
      drafts[index].completed = false
      drafts[index].assumed = false
      drafts[index].filledBy = nil
      drafts[index].recordedAt = nil
      drafts[index].loggedSetID = nil
    }
    exerciseChecks[dayID] = nil
    state = .loaded(plan: day, drafts: drafts)
    prefillAllDayAnchors()
  }

  private func performDayCompletion(
    _ day: StudentPlanDay, studentID: UUID, presentsCelebration: Bool, fill: [DayCompletionFill]?
  ) async -> Bool {
    do {
      guard
        let completion = try await sendDayCompletion(
          day, studentID: studentID, presentsCelebration: presentsCelebration,
          fill: fill)
      else {
        isCompletionSending = false
        if currentDay?.id == day.id {
          completionPhase = nil
          replaceCurrentDay(day, updatesPlanDays: false)
        }
        return false
      }
      isCompletionSending = false
      if presentsCelebration, currentDay?.id == day.id {
        telemetry.saved(day: day.id, rows: currentDrafts ?? [])
      }
      await applyCompletionMutation(
        fallback: day.replacingCompletion(
          completedAt: completion.completedAt,
          source: completion.source, actualDate: completion.actualCompletionDate
        ),
        studentID: studentID
      )
      return true
    } catch let error as PlanDayCompletionError {
      actionErrorMessage = error.localizedMessage
    } catch {
      if presentsCelebration, Self.isConnectivityFailure(error),
        deferCompletionUntilOnline(day)
      {
        return true
      }
      actionErrorMessage = StudentStrings.localized(.todayWorkoutViewModel001)
    }
    if presentsCelebration {
      isCompletionSending = false
      if let visibleDay = currentDay, visibleDay.id == day.id {
        completionPhase = nil
        replaceCurrentDay(
          visibleDay.replacingCompletion(
            completedAt: day.completedAt, source: day.completionSource
          )
        )
      }
    }
    return false
  }

  /// Offline with every set synced and every video delivered: the reward has
  /// already been shown, so keep it and let the durable gate send completion
  /// once the network returns (same wait the video path uses, zero videos).
  private func deferCompletionUntilOnline(_ day: StudentPlanDay) -> Bool {
    guard let queue = setSyncQueue, queue.videoCompletion != nil else { return false }
    do {
      try queue.completionGate.waitForVideos(
        dayID: day.id, trainingDate: day.scheduledDate, startedAt: now(),
        scope: currentDay?.id == day.id ? currentDrafts.map(WorkoutVideoScope.init) : nil)
    } catch {
      return false
    }
    guard queue.completionGate.videoWait(dayID: day.id) != nil else { return false }
    isCompletionSending = false
    restorePendingCompletion(for: day)
    Task { await queue.videoCompletion?.refresh() }
    return true
  }

  static func isConnectivityFailure(_ error: any Error) -> Bool {
    if error is URLError { return true }
    return (error as NSError).domain == NSURLErrorDomain
  }

  func receiveVideoCompletion() async {
    guard let studentID = currentStudentID, let queue = setSyncQueue, queue.studentID == studentID,
      let results = queue.videoCompletion?.completed
    else { return }
    var selected: StudentPlanDay?
    for (dayID, result) in results {
      guard let pending = deferredCompletions[dayID], pending.receipt == nil,
        queue.completionGate.videoWait(dayID: dayID) == nil, result.studentID == studentID
      else { continue }
      deferredCompletions[dayID]?.receipt = result
      guard let day = planDays.first(where: { $0.id == dayID }) else { continue }
      let completed = day.replacingCompletion(
        completedAt: result.completedAt, source: result.source,
        actualDate: result.actualCompletionDate)
      planProjection = planProjection.map { replacingDay(completed, in: $0) }
      planDays = planProjection?.days ?? planDays
      planLogsSnapshot = nil
      if currentDay?.id == day.id {
        replaceCurrentDay(completed)
        telemetry.saved(day: day.id, rows: currentDrafts ?? [])
        selected = completed
      } else {
        completionRevision += 1
      }
    }
    if let selected {
      await applyCompletionMutation(fallback: selected, studentID: studentID)
    }
  }

  private func prepareSetSyncCompletion(
    dayID: UUID, fill: [DayCompletionFill]?, later: Bool
  ) async -> Bool {
    guard let queue = setSyncQueue, let coordinator = setSyncCompletion else { return true }
    let canDeferSets = queue.videoCompletion != nil && !queue.hasRejected(dayID: dayID)
    if !canDeferSets,
      !(await coordinator.prepare(dayID: dayID, retry: coordinator.phase == .failed, later: later))
    {
      return false
    }
    do {
      try queue.completionGate.request(
        dayID: dayID, actualCompletionDate: queue.completionGate.actualCompletionDate(dayID: dayID),
        fill: fill, finishLater: later)
    } catch {
      actionErrorMessage = Self.recordingErrorMessage(for: error)
      return false
    }
    return true
  }

  private func sendDayCompletion(
    _ day: StudentPlanDay, studentID: UUID, presentsCelebration: Bool, fill: [DayCompletionFill]?
  ) async throws -> PlanDayCompletion? {
    guard presentsCelebration else {
      return try await plans.completeDay(id: day.id, studentID: studentID)
    }
    let complete = {
      try await WorkoutCompletionRequest().complete(
        dayID: day.id, studentID: studentID, plans: self.plans,
        actualCompletionDate: self.setSyncQueue?.completionGate.actualCompletionDate(dayID: day.id),
        fill: fill,
        sleep: self.completionSleep)
    }
    if let queue = setSyncQueue {
      return try await queue.completionGate.completeIfReady(
        dayID: day.id, setsSynced: queue.pendingCount(dayID: day.id) == 0,
        videosDelivered: true, complete: complete)
    }
    return try await complete()
  }

  private func beginQuickLog(day: StudentPlanDay, plan: QuickLogPlan) {
    let attemptKey = "\(day.id.uuidString)|\(plan.loggedDate)"
    if quickLogAttemptKey != attemptKey {
      quickLogAttemptKey = attemptKey
      quickLogWrittenSlots = []
    }
  }

  func quickLog(plan: QuickLogPlan) async -> QuickLogOutcome {
    guard !pastDayIsReadOnly else { return .noIncludedSets }
    guard plan.hasIncludedSets else { return .noIncludedSets }
    guard let studentID = currentStudentID, let day = currentDay else {
      return .partialFailure(writtenCount: 0, failedIndex: 0)
    }
    let binding = planNotices?.request?.id
    beginQuickLog(day: day, plan: plan)
    actionErrorMessage = nil
    recordingGeneration += 1
    let entries = plan.entries(studentID: studentID)
    let operation = telemetry.operation("backfill", day: day.id)
    let initialCount = quickLogWrittenSlots.count
    defer {
      telemetry.finish(operation, affected: max(0, quickLogWrittenSlots.count - initialCount))
    }
    for (index, entry) in entries.enumerated() {
      let slot = QuickLogSlot(
        planExerciseID: entry.log.planExerciseID,
        setIndex: entry.log.setIndex
      )
      guard !quickLogWrittenSlots.contains(slot) else { continue }
      if let message = entry.draft.missingFreeWeightMessage {
        actionErrorMessage = message
        return .partialFailure(writtenCount: quickLogWrittenCount(entries), failedIndex: index)
      }
      do {
        let persisted = try await logs.recordSet(entry.log)
        planNotices?.recorded(persisted, binding: binding, replacing: entry.draft)
        telemetry.backfilled(entry.draft, log: persisted, operation: operation)
        quickLogWrittenSlots.insert(slot)
        mergePersistedLog(persisted)
        applyQuickLogWrite(persisted, draft: entry.draft)
        let family = Self.exerciseFamily(
          in: day,
          planExerciseID: entry.draft.planExerciseID,
          onboarding: onboardingProfile
        )
        _ = await recordE1RMPoint(
          for: entry.draft,
          log: persisted,
          studentID: studentID,
          family: family,
          registeredOneRMKg: onboardingProfile?.registeredOneRMKg(for: family),
          occurredAt: plan.loggedAt
        )
      } catch {
        return .partialFailure(writtenCount: quickLogWrittenCount(entries), failedIndex: index)
      }
    }

    return await completeDay(day) ? .completed : .completionFailed
  }

  private func quickLogWrittenCount(_ entries: [QuickLogPlan.Entry]) -> Int {
    entries.count {
      quickLogWrittenSlots.contains(
        QuickLogSlot(planExerciseID: $0.log.planExerciseID, setIndex: $0.log.setIndex))
    }
  }

  func makeQuickLogPlan() -> QuickLogPlan? {
    guard !pastDayIsReadOnly else { return nil }
    // A fresh sheet is a fresh attempt: forget the previous attempt's slots.
    quickLogAttemptKey = nil
    quickLogWrittenSlots = []
    // Recommended dates do not restrict recording on unsettled published-plan days.
    let today = calendar.startOfDay(for: now())
    guard currentDay != nil, let drafts = currentDrafts, !drafts.isEmpty else { return nil }
    var prefilledDrafts = drafts
    var automaticWeightRowIDs: Set<UUID> = []
    for index in prefilledDrafts.indices where prefilledDrafts[index].actualWeight == nil {
      let rowID = prefilledDrafts[index].id
      guard let suggestedWeight = weightSuggestionOutcome(forSetID: rowID).suggestion?.weightKg
      else { continue }
      prefilledDrafts[index].actualWeight = suggestedWeight
      automaticWeightRowIDs.insert(rowID)
    }
    return QuickLogPlan(
      drafts: prefilledDrafts,
      selectedDate: today,
      allowedDateRange: quickLogDateRange(through: today),
      calendar: calendar,
      automaticWeightRowIDs: automaticWeightRowIDs
    )
  }

  private func quickLogDateRange(through today: Date) -> ClosedRange<Date> {
    guard let currentDay, let planProjection else { return today...today }
    let days = StudentPlanSequence.orderedDays(in: planProjection)
    let currentIndex = days.firstIndex(where: { $0.id == currentDay.id }) ?? 0
    let previousCompletedDay = days[..<currentIndex].reversed().first { $0.completedAt != nil }
    let previousExerciseIDs = Set(previousCompletedDay?.exercises.map(\.id) ?? [])
    // The training day, not the write timestamp: a backfilled previous day
    // carries `loggedDate` earlier than its `loggedAt`.
    let previousTrainingDay = planLogsSnapshot?.logs
      .filter { previousExerciseIDs.contains($0.planExerciseID) }
      .map { $0.loggedDay(calendar: calendar) }
      .min()
    let fallback = planProjection.publishedAt ?? planProjection.startDate
    let requestedLowerBound = previousTrainingDay ?? calendar.startOfDay(for: fallback)
    return min(requestedLowerBound, today)...today
  }

  /// Mirror a successful quick-log write into the live drafts so a partial
  /// failure leaves the day in the recording state (≥1 real set → the summary
  /// card and its quick-log entry give way, per spec 071).
  private func applyQuickLogWrite(_ persisted: StudentSetLog, draft: SetRowDraft) {
    guard var drafts = currentDrafts,
      let index = drafts.firstIndex(where: { $0.id == draft.id })
    else { return }
    drafts[index].actualWeight = persisted.weightKg
    drafts[index].actualReps = draft.prescribed.keptReps(persisted.reps)
    drafts[index].isRPEPlaceholder = nil
    drafts[index].actualRPE = persisted.rpe
    drafts[index].actualRIR = persisted.actualRIR
    drafts[index].completed = persisted.completed
    drafts[index].failed = persisted.failed
    drafts[index].assumed = false
    drafts[index].filledBy = nil
    drafts[index].loggedSetID = persisted.id
    switch state {
    case .loaded(let plan, _): state = .loaded(plan: plan, drafts: drafts)
    case .recording(let plan, _, let rowIndex):
      state = .recording(plan: plan, drafts: drafts, rowIndex: rowIndex)
    case .idle, .loading, .noPlan, .error: break
    }
  }

  public func undoCurrentDayCompletion() async -> Bool {
    guard !isCompletionMutationInFlight,
      let studentID = currentStudentID,
      let day = currentDay, setSyncQueue?.completionGate.pendingDays.contains(day.id) != true
    else { return false }
    isCompletionMutationInFlight = true
    defer { isCompletionMutationInFlight = false }
    actionErrorMessage = nil
    do {
      try await plans.undoDayCompletion(id: day.id, studentID: studentID)
      try setSyncQueue?.completionGate.forget(dayID: day.id)
      deferredCompletions[day.id] = nil
      if finishedOpenSetsDayID == day.id { clearFinishedOpenSets() }
      clearFilledRows(dayID: day.id)
      planLogsSnapshot = nil
      await applyCompletionMutation(
        fallback: day.replacingCompletion(completedAt: nil, source: nil),
        studentID: studentID
      )
      if browsingPastPlan {
        isCompletionMutationInFlight = false
        await returnToCurrentPlan()
      }
      return true
    } catch let error as PlanDayCompletionError {
      actionErrorMessage = error.localizedMessage
    } catch {
      actionErrorMessage = StudentStrings.localized(.todayWorkoutViewModel002)
    }
    return false
  }

  /// Applies a completion projection fetched by another mounted student
  /// surface without asking the repository for the same sequence tree again.
  func applyPlanProjection(_ plan: StudentPlanView, restoringPastDay: Bool = false) {
    guard !browsingPastPlan || restoringPastDay,
      planProjection == nil || planProjection?.cycleID == plan.cycleID
    else { return }
    let plan = projectingDeferredCompletions(in: resolvingLocalSkips(in: plan))
    invalidateNewlyCompletedDays(in: plan)
    planProjection = plan
    planDays = plan.days
    updateSkipDefault(in: plan)
    updatePlanContextIfNeeded(
      Self.planContext(from: plan, selectedDayID: currentDay?.id)
    )
    guard let currentDay,
      let projectedDay = plan.days.first(where: { $0.id == currentDay.id })
    else { return }
    replaceCurrentDay(projectedDay)
    restorePendingCompletion(for: projectedDay)
  }

  var pastDayIsReadOnly: Bool {
    if let day = currentDay, skipStatus(for: day.id) == .approved { return true }
    guard browsingPastPlan else { return false }
    guard let day = currentDay else { return true }
    return !canWrite(day) && currentDrafts?.contains(where: { canWrite(day, row: $0) }) != true
  }

  func canWrite(_ day: StudentPlanDay, row: SetRowDraft? = nil) -> Bool {
    guard !unconfirmedSettledDays.contains(day.id), skipStatus(for: day.id) != .approved
    else { return false }
    return FlexibleTrainingDay.canWrite(
      day, in: planDays, row: row, pastPlan: browsingPastPlan, now: now(), calendar: calendar)
  }

  func canWriteRow(_ row: SetRowDraft) -> Bool {
    guard let day = currentDay,
      let current = currentDrafts?.first(where: { $0.id == row.id })
    else { return false }
    return canWrite(day, row: current)
  }

  func openSetCount(for day: StudentPlanDay) -> Int {
    guard !unconfirmedSettledDays.contains(day.id) else { return 0 }
    guard day.completedAt != nil, day.completionSource != "backfill" else { return 0 }
    if day.id == currentDay?.id { return TrainingSetProgress(currentDrafts ?? []).remaining }
    let queue = setSyncQueue?.studentID == currentStudentID ? setSyncQueue : nil
    if deferredCompletions[day.id]?.fillsRemaining == true { return 0 }
    return day.exercises.reduce(0) { total, exercise in
      let logs = displayedLogs[exercise.id] ?? []
      return total
        + exercise.prescribedSets.count { set in
          let log = logs.first { $0.setIndex == set.setIndex }
          let filled =
            log?.filledBy != nil
            || set.planFill(replacing: log, completedAt: day.completedAt) != nil
          if let latest = queue?.records.last(where: {
            $0.dayID == day.id && $0.draft.planExerciseID == exercise.id
              && $0.draft.prescribed.setIndex == set.setIndex && !$0.confirmed
          }), !latest.supersededByFill(filled) {
            return latest.draft.needsTrainingResult
          }
          return !filled && (log?.needsTrainingResult ?? true)
        }
    }
  }

  var trainingEmptyState: TrainingEmptyStatePresentation? {
    if let day = currentDay, skipStatus(for: day.id) == .approved { return nil }
    guard !browsingPastPlan, !isPreviewingPlan,
      let empty = TrainingEmptyStatePresentation.resolve(plan: planProjection, now: now())
    else { return nil }
    let today = Self.gymDate(now(), calendar: calendar)
    for day in planDays where day.completedAt != nil && day.completionSource != "backfill" {
      if openSetCount(for: day) > 0 { return nil }
      if day.id == currentDay?.id {
        if currentDrafts?.contains(where: { canWrite(day, row: $0) }) == true { return nil }
      } else if day.exercises.contains(where: { exercise in
        displayedLogs[exercise.id]?.contains { $0.loggedDate == today && $0.filledBy == nil }
          == true
      })
        || setSyncQueue?.records.contains(where: {
          $0.dayID == day.id && $0.isMakeup == true && $0.loggedDate == today
        }) == true
      {
        return nil
      }
    }
    return empty
  }

  // The local count reaches zero on enqueue. Only the last acknowledgement
  // for this visit can start the toast and its two-second timer.
  var confirmedOpenSetsDayID: UUID? {
    guard let id = finishedOpenSetsDayID, currentDay?.id == id, currentDay?.completedAt != nil,
      allPrescribedSetsRecorded, (setSyncQueue?.pendingCount(dayID: id) ?? 0) == 0
    else { return nil }
    return id
  }

  func clearFinishedOpenSets() { finishedOpenSetsDayID = nil }

  var retryRejectedSets: (() -> Void)? {
    guard let day = currentDay, day.completedAt != nil,
      let queue = setSyncQueue, queue.studentID == currentStudentID,
      queue.hasRejected(dayID: day.id)
    else { return nil }
    return { queue.retryNow(dayID: day.id) }
  }

  private func resultDate(
    for row: SetRowDraft, on day: StudentPlanDay, addingResult: Bool, at date: Date
  ) -> String? {
    guard day.completedAt != nil, TrainingSetProgress.isPrescribed(row)
    else { return nil }
    if row.needsTrainingResult && addingResult { return Self.gymDate(date, calendar: calendar) }
    return canWrite(day) ? nil : row.loggedDate
  }

  var currentDay: StudentPlanDay? {
    switch state {
    case .loaded(let day, _), .recording(let day, _, _): day
    case .idle, .loading, .noPlan, .error: nil
    }
  }

  private func replaceCurrentDay(_ day: StudentPlanDay, updatesPlanDays: Bool = true) {
    // Reset local student-added checks once when the day becomes complete.
    if currentDay?.id == day.id, currentDay?.completedAt == nil, day.completedAt != nil {
      exerciseChecks[day.id] = nil
      collapseCompletedExercise(day.id)
    }
    if updatesPlanDays, let index = planDays.firstIndex(where: { $0.id == day.id }) {
      planDays[index] = day
    }
    switch state {
    case .loaded(_, let drafts): state = .loaded(plan: day, drafts: drafts)
    case .recording(_, let drafts, let rowIndex):
      state = .recording(plan: day, drafts: drafts, rowIndex: rowIndex)
    case .idle, .loading, .noPlan, .error: break
    }
  }

  // The publication date does not change when the server fills a set. Allow
  // the next load to replace a plan-only result with the actual set log.
  private func invalidateCachedFillResults(in plan: StudentPlanView) {
    guard planLogsSnapshot?.isAuthoritative == false else { return }
    for day in plan.days where day.completedAt != nil {
      if day.exercises.contains(where: { $0.prescribedSets.contains { $0.filledBy != nil } }) {
        planLogsSnapshot = nil
        return
      }
    }
  }

  @discardableResult
  private func invalidateNewlyCompletedDays(in plan: StudentPlanView, excluding dayID: UUID? = nil)
    -> Bool
  {
    guard plan.cycleID == planProjection?.cycleID else { return false }
    let previouslyOpen = Set(planDays.filter { $0.completedAt == nil }.map(\.id))
    let settled = plan.days.filter {
      $0.id != dayID && $0.completedAt != nil && previouslyOpen.contains($0.id)
    }
    guard !settled.isEmpty else { return false }
    planLogsSnapshot = nil
    unconfirmedSettledDays.formUnion(settled.map(\.id))
    return true
  }

  // A server refresh may settle another day, with or without new logs. Reload
  // the invalidated plan cache once. Never republish a plan after this await.
  private func refreshSettledResults(in plan: StudentPlanView, studentID: UUID) async {
    let generation = loadGeneration
    let recording = recordingGeneration
    let revision = completionRevision
    guard let records = try? await readPlanLogs(for: plan, studentID: studentID),
      records.isAuthoritative,
      isCurrentLoad(generation), currentStudentID == studentID,
      revision == completionRevision, planProjection?.cycleID == plan.cycleID
    else { return }
    unconfirmedSettledDays.subtract(plan.days.map(\.id))
    if recordingGeneration == recording {
      cachePlanLogs(records, for: plan)
      displayedLogs = Dictionary(grouping: records.planned, by: \.planExerciseID)
    } else {
      // A newer write owns the visible rows and their cache. Only take results
      // from the other completed days, leaving the next load to reconcile.
      let byExercise = Dictionary(grouping: records.planned, by: \.planExerciseID)
      for day in plan.days where day.completedAt != nil && day.id != currentDay?.id {
        for exercise in day.exercises { displayedLogs[exercise.id] = byExercise[exercise.id] }
      }
    }
  }

  private func refreshCompletion(for dayID: UUID, studentID: UUID) async {
    guard let plan = try? await plans.refreshCurrentPlan(studentID: studentID),
      currentDay?.id == dayID, plan.cycleID == planProjection?.cycleID
    else { return }
    let refreshed = projectingDeferredCompletions(in: plan)
    guard let day = refreshed.days.first(where: { $0.id == dayID }),
      refreshed != planProjection || handoffCurrentPlan != nil
    else { return }
    guard setSyncQueue?.completionGate.pendingDays.contains(dayID) != true,
      !isCompletionMutationInFlight
    else { return }
    let settled = invalidateNewlyCompletedDays(in: refreshed, excluding: dayID)
    if planDays != refreshed.days { planLogsSnapshot = nil }
    planProjection = refreshed
    planDays = refreshed.days
    if refreshed.handoff?.currentPlanID == refreshed.cycleID { handoffCurrentPlan = nil }
    replaceCurrentDay(day)
    completionRevision += 1
    if settled { await refreshSettledResults(in: refreshed, studentID: studentID) }
  }

  private func applyCompletionMutation(
    fallback: StudentPlanDay,
    studentID: UUID
  ) async {
    planLogsSnapshot = nil
    let completedDay: StudentPlanDay
    var settled = false
    let plan = try? await plans.refreshCurrentPlan(studentID: studentID)
    let refreshed = plan.map { projectingDeferredCompletions(in: $0) }
    if let refreshed,
      let day = refreshed.days.first(where: { $0.id == fallback.id }),
      (day.completedAt == nil) == (fallback.completedAt == nil)
    {
      settled = invalidateNewlyCompletedDays(in: refreshed, excluding: fallback.id)
      planProjection = refreshed
      planDays = refreshed.days
      completedDay = day
    } else {
      planProjection = planProjection.map { replacingDay(fallback, in: $0) }
      if let refreshed, let handoff = refreshed.handoff,
        let entry = handoff.plans.first(where: { $0.id == planProjection?.cycleID }),
        entry.status == .past
      {
        planProjection?.handoff = handoff
        handoffCurrentPlan = refreshed
      }
      completedDay = fallback
    }
    // A load/refresh may have moved the visible day while the completion was
    // in flight (quick-log writes span several awaits). Only the day that is
    // still on screen gets its `plan` swapped; another day keeps its drafts.
    if currentDay?.id == completedDay.id {
      replaceCurrentDay(completedDay)
    }
    completionRevision += 1
    if settled, let refreshed { await refreshSettledResults(in: refreshed, studentID: studentID) }
  }

  private func replacingDay(_ day: StudentPlanDay, in plan: StudentPlanView) -> StudentPlanView {
    StudentPlanView(
      cycleID: plan.cycleID,
      dateWindow: plan.dateWindow,
      handoff: plan.handoff,
      daySkipEnabled: plan.daySkipEnabled,
      actualCompletionDateEnabled: plan.actualCompletionDateEnabled,
      weekIndex: plan.weekIndex,
      startDate: plan.startDate,
      endDate: plan.endDate,
      planKind: plan.planKind,
      publishedAt: plan.publishedAt,
      totalShiftDays: plan.totalShiftDays,
      latestShiftCreatedAt: plan.latestShiftCreatedAt,
      days: plan.days.map { $0.id == day.id ? day : $0 }
    )
  }

  private func validateCompletion(_ draft: TodayWorkoutSetRowDraft, completed: Bool) -> Bool {
    // Empty weight is a valid execution value in the all-day sheet.
    !draft.incompleteWarmup && (draft.actualWeight.map { !$0.isNaN && $0 >= 0 } ?? true)
  }

  // Keeping the repository write, durable e1RM effects, and generation-gated
  // UI merge together makes their required ordering explicit.
  // swiftlint:disable:next function_body_length
  private func performPersist(
    rowIndex: Int, completed: Bool, failed: Bool, generation: Int, startsRestTimer: Bool,
    interaction: Int? = nil, keypad: WorkoutKeypadSession? = nil
  ) async -> Bool {
    guard let studentID = currentStudentID else {
      actionErrorMessage = StudentStrings.localized(.todayWorkoutViewModel003)
      return false
    }
    guard case .loaded(let plan, let drafts) = state, drafts.indices.contains(rowIndex),
      canWrite(plan, row: drafts[rowIndex]),
      validateCompletion(drafts[rowIndex], completed: completed)
    else { return false }
    actionErrorMessage = nil
    let nextDrafts = drafts
    var draft = nextDrafts[rowIndex]
    recordingGeneration += 1
    state = .recording(plan: plan, drafts: nextDrafts, rowIndex: rowIndex)

    let timestamp = now()
    let log = Self.makeLog(
      from: draft,
      studentID: studentID,
      completed: completed,
      failed: failed,
      loggedAt: timestamp,
      loggedDate: resultDate(for: draft, on: plan, addingResult: completed || failed, at: timestamp)
    )
    let family = Self.exerciseFamily(
      in: plan,
      planExerciseID: draft.planExerciseID,
      onboarding: onboardingProfile
    )
    let registeredOneRMKg = onboardingProfile?.registeredOneRMKg(for: family)

    do {
      let binding = planNotices?.request?.id
      let previouslyCompleted = !drafts[rowIndex].needsTrainingResult
      let recorder = telemetry.capture()
      let persisted = try await logs.recordSet(log)
      planNotices?.recorded(persisted, binding: binding, replacing: draft)
      telemetry.logged(draft, completed: completed, failed: failed, recorder: recorder)
      await applySavedSet(
        persisted, for: draft, family: family, registeredOneRMKg: registeredOneRMKg,
        previouslyCompleted: previouslyCompleted)
      // The page moved to another day while recordSet was in flight: the log
      // and its domain side effects are safely persisted. The reload owns UI
      // state, so don't merge stale flags or surface its PR in the new day.
      guard isCurrentLoad(generation) else {
        restoreRecordingStateIfStillVisible(plan: plan, rowIndex: rowIndex)
        return true
      }
      // Merge into the latest drafts: field syncs may have landed while
      // recordSet was in flight; restoring the captured array would drop them.
      var latestDrafts = currentDrafts ?? nextDrafts
      draft = latestDrafts.indices.contains(rowIndex) ? latestDrafts[rowIndex] : draft
      draft.applyPersistResult(persisted, completed: completed, failed: failed)
      if latestDrafts.indices.contains(rowIndex) {
        latestDrafts[rowIndex] = draft
      }
      state = .loaded(plan: plan, drafts: latestDrafts)
      didSaveSet(
        draft, replacing: drafts[rowIndex], startsRestTimer: startsRestTimer,
        canAdvance: interaction == exerciseInteraction, keypad: keypad)

      await finishIfAllRecorded(dayID: plan.id)

      return true
    } catch {
      if isCurrentLoad(generation) {
        state = .loaded(plan: plan, drafts: currentDrafts ?? drafts)
      } else {
        restoreRecordingStateIfStillVisible(plan: plan, rowIndex: rowIndex)
      }
      if !error.isTaskCancellation {
        actionErrorMessage = Self.recordingErrorMessage(for: error)
      }
      return false
    }
  }

  /// Direct writes and sync receipts share the same first-completion and cleanup rules.
  private func applySavedSet(
    _ log: StudentSetLog, for draft: SetRowDraft, family: LiftFamily?,
    registeredOneRMKg: Decimal?, previouslyCompleted: Bool = false, occurredAt: Date? = nil
  ) async {
    var result = SavedSetResult(
      previous: displayedLogs[log.planExerciseID]?.first { $0.setIndex == log.setIndex },
      log: log, draft: draft, family: family, registeredOneRMKg: registeredOneRMKg,
      previouslyCompleted: previouslyCompleted, occurredAt: occurredAt)
    mergePersistedLog(log)
    if draft.prescribed.isFailure {
      let slot = FailureSlot(exercise: log.planExerciseID, index: log.setIndex)
      if let held = heldResults.removeValue(forKey: slot) { result.previous = held.previous }
      if editingFailure != nil || awaitsSync(slot) {
        heldResults[slot] = result
        return
      }
    }
    await applyDerivedResult(result)
  }

  /// Every digit is saved at once, but a count is final only when the keypad has closed
  /// and its last write is confirmed. A partial number must not create or remove a PR.
  func beginFailureEdit(_ draft: SetRowDraft) {
    let slot =
      draft.prescribed.isFailure
      ? FailureSlot(exercise: draft.planExerciseID, index: draft.prescribed.setIndex) : nil
    guard let slot else { return endFailureEdit() }
    editingFailure = slot
  }

  private func endFailureEdit() {
    guard editingFailure != nil else { return }
    editingFailure = nil
    let lastSave = allDaySave
    allDaySave = Task {
      await lastSave?.value
      // One keypad session can change several rows. Settle them together, in set order.
      for slot in heldResults.keys.sorted(by: { $0.index < $1.index }) {
        guard editingFailure == nil else { return }
        if !awaitsSync(slot), let result = heldResults.removeValue(forKey: slot) {
          await applyDerivedResult(result)
        }
      }
      if let studentID = currentStudentID, editingFailure == nil {
        await repairPendingResults(studentID: studentID)
      }
    }
  }

  private func hasDerivedRecord(_ log: StudentSetLog, exerciseID: UUID) async -> Bool {
    let student = log.studentID
    let points = try? await e1rmRepo.fetchHistory(studentId: student, exerciseId: exerciseID)
    if points?.contains(where: { $0.setLogId == log.id }) == true { return true }
    // High reps give no estimate and may not be a record, yet still raise the weight baseline.
    let baselines = try? await e1rmRepo.fetchWeightBaselines(studentId: student)
    if baselines?.contains(where: { $0.setLogId == log.id }) == true { return true }
    let events = try? await e1rmRepo.prEvents(studentId: student, since: .distantPast)
    return events?.contains { $0.setLogId == log.id } == true
  }

  private func awaitsSync(_ slot: FailureSlot) -> Bool {
    setSyncQueue?.records.contains {
      $0.isPending && $0.draft.planExerciseID == slot.exercise
        && $0.draft.prescribed.setIndex == slot.index
    } == true
  }

  private func applyDerivedResult(_ result: SavedSetResult) async {
    let (log, draft) = (result.log, result.draft)
    let failure = draft.prescribed.isFailure
    var clearedCount = false
    if failure, log.reps < 1, draft.loggedSetID != nil {
      // A refresh may have recorded a partial count, so ask the history and not only the baseline.
      clearedCount = await hasDerivedRecord(log, exerciseID: draft.exerciseID)
    }
    if draft.loggedSetID != nil,
      draft.actualWeight == nil || clearedCount || (draft.isExtra && !failure)
    {
      await repairStudentDerived(setID: log.id, studentID: log.studentID)
    }
    guard log.completed else { return }
    if failure {
      let recorded = result.previous.map { $0.completed && $0.reps > 0 } == true
      guard log.reps > 0, !recorded else { return }
    } else if result.previouslyCompleted && !draft.isExtra && draft.filledBy == nil {
      return
    }
    if let event = await recordE1RMPoint(
      for: draft, log: log, studentID: log.studentID, family: result.family,
      registeredOneRMKg: result.registeredOneRMKg, occurredAt: result.occurredAt)
    {
      try? await e1rmRepo.acknowledgePR(eventId: event.id)
    }
  }

  nonisolated static func makeLog(
    from draft: SetRowDraft,
    studentID: UUID,
    completed: Bool,
    failed: Bool,
    loggedAt: Date,
    loggedDate: String? = nil, queuedReps: Int? = nil
  ) -> StudentSetLog {
    // An effort-only save must not turn a live suggestion into a manual weight on reload.
    let automaticWeight =
      draft.prescribed.tracksAutomaticWeight && draft.actualWeight == draft.allDayOriginalWeight
    return StudentSetLog(
      id: draft.loggedSetID ?? UUID(),
      studentID: studentID,
      planExerciseID: draft.planExerciseID,
      setIndex: draft.prescribed.setIndex,
      loggedAt: loggedAt,
      loggedDate: loggedDate,
      weightKg: !completed && !failed && automaticWeight ? nil : draft.actualWeight,
      reps: queuedReps ?? draft.logReps, toFailure: draft.prescribed.isFailure ? true : nil,
      rpe: draft.actualRPE, actualRIR: draft.actualRIR,
      completed: completed,
      failed: failed,
      isWarmup: draft.isWarmup
    )
  }

  public func adjustRestTimer(bySeconds delta: Int) { restRing.adjust(by: delta) }

  public func skipRestTimer() { restRing.end() }

  private func didSaveSet(
    _ row: SetRowDraft, replacing original: SetRowDraft, startsRestTimer: Bool,
    canAdvance: Bool = true, keypad: WorkoutKeypadSession? = nil
  ) {
    let addsResult = original.needsTrainingResult && !row.needsTrainingResult
    if row.needsTrainingResult, !original.needsTrainingResult,
      let day = currentDay, retriesLater(day.id),
      TrainingSetProgress(currentDrafts ?? []).done == 0
    {
      discardFinishLater(day.id)
    }
    if let day = currentDay, day.completedAt != nil, TrainingSetProgress.isPrescribed(row) {
      if row.needsTrainingResult {
        finishedOpenSetsDayID = nil
      } else if addsResult && allPrescribedSetsRecorded {
        restRing.completeToday()
        finishedOpenSetsDayID = day.id
      }
    }
    if startsRestTimer && row.completed && !row.failed
      && (!original.completed || original.needsTrainingResult)
    {
      lastRestSetID = row.id
    }
    prefillAllDayAnchors()
    // Both a confirmed write and a durable queue insertion have updated currentDrafts here.
    if row.needsTrainingResult, finishingExerciseID == row.planExerciseID {
      cancelExerciseAdvance()
    }
    if let keypad, canAdvance, addsResult, row.prescribed.isFailure, row.enteredReps == nil {
      automaticRepsRow = row.id
      keypad.openAllDay(draft: row, viewModel: self, field: .reps)
    }
    guard automaticRepsRow == nil, canAdvance, !allDayWriting, !row.isExtra, !row.isStudentAdded,
      !row.isWarmup,
      original.needsTrainingResult, !row.needsTrainingResult,
      currentDay?.completedAt != nil || !allPrescribedSetsRecorded,
      expandedAllDayExerciseID == row.planExerciseID,
      completedAllDayExerciseIDs.contains(row.planExerciseID)
    else { return }
    scheduleExerciseAdvance(after: row.planExerciseID)
  }

  var currentRestExercise: SetRowDraft? {
    if let lastRestSetID,
      let row = currentDrafts?.first(where: { $0.id == lastRestSetID && $0.completed && !$0.failed }
      )
    {
      return row
    }
    let groups = allDaySheet
    let id = RestRingModel.currentExercise(
      ids: groups.map(\.id), expanded: expandedAllDayExerciseID,
      highlighted: groups.first { $0.node == .current }?.id)
    return groups.first { $0.id == id }?.rows.first
  }

  var currentRestSeconds: Int {
    guard let row = currentRestExercise else { return restRing.settings.mainSeconds }
    return restSeconds(for: row)
  }

  private func restSeconds(for row: SetRowDraft) -> Int {
    return RestRingModel.duration(
      coachSeconds: row.prescribed.restSeconds, isAccessory: row.isAccessory,
      main: restRing.settings.mainSeconds, accessory: restRing.settings.accessorySeconds)
  }

  private func acknowledgeUnacknowledgedPRs(studentID: UUID) async {
    let events = (try? await e1rmRepo.unacknowledgedPRs(studentId: studentID)) ?? []
    for event in events {
      try? await e1rmRepo.acknowledgePR(eventId: event.id)
    }
  }

  private func mutateDraft(
    rowIndex: Int,
    editedField: EditedDraftField,
    update: (inout SetRowDraft) -> Void
  ) {
    switch state {
    case .loaded(let plan, let drafts), .recording(let plan, let drafts, _):
      guard drafts.indices.contains(rowIndex), canWrite(plan, row: drafts[rowIndex]) else {
        return
      }
      invalidatePlanNavigation()
      var nextDrafts = drafts
      update(&nextDrafts[rowIndex])
      guard storeUnfilledDraft(nextDrafts[rowIndex], day: plan) else { return }
      editedDraftFields[draftIdentity(for: nextDrafts[rowIndex]), default: []]
        .insert(editedField)
      state = .loaded(plan: plan, drafts: nextDrafts)
      if nextDrafts[rowIndex].completed, let key = nextDrafts[rowIndex].rowKey {
        prefillAllDayAnchors(referencing: key)
      }
    default:
      return
    }
  }

  private func draftIdentity(for draft: SetRowDraft) -> DraftIdentity {
    DraftIdentity(
      exerciseID: draft.exerciseID,
      planExerciseSortOrder: draft.planExerciseSortOrder,
      setIndex: draft.prescribed.setIndex
    )
  }

  private func isCurrentLoad(_ generation: Int) -> Bool {
    generation == loadGeneration
  }

  private func canApplyLoad(_ generation: Int, recordingGeneration: Int) -> Bool {
    isCurrentLoad(generation)
      && self.recordingGeneration == recordingGeneration
  }

  private func restoreRecordingStateIfStillVisible(
    plan: StudentPlanDay,
    rowIndex: Int
  ) {
    guard case .recording(let currentPlan, let drafts, let currentRowIndex) = state,
      currentPlan.id == plan.id,
      currentRowIndex == rowIndex
    else {
      return
    }
    state = .loaded(plan: currentPlan, drafts: drafts)
  }

  private static func planContext(
    from plan: StudentPlanView?,
    selectedDayID: UUID?
  ) -> TodayWorkoutPlanContext? {
    guard let plan else { return nil }
    let selectedDay =
      plan.days.first { $0.id == selectedDayID }
      ?? StudentPlanSequence(days: plan.days).cursorDay
    return TodayWorkoutPlanContext(
      planKind: plan.planKind,
      weekIndex: selectedDay?.weekNumber ?? plan.weekIndex,
      startDate: plan.startDate
    )
  }

  static func planRange(
    for plan: StudentPlanView,
    now: Date
  ) -> ClosedRange<Date> {
    guard let first = plan.days.map(\.scheduledDate).min(), let last = plan.days.map(\.date).max()
    else { return Date.distantPast...Date.distantFuture }
    // Quick-log can date training back to publication, before the first
    // recommendation (spec 081). Keep pre-shift logs and training beyond the
    // schedule too; a future publication fallback is clamped to today.
    let earliestTrainingDate = min(first, plan.publishedAt ?? plan.startDate, now)
    let lowerBound = earliestTrainingDate.addingTimeInterval(-86_400)
    return lowerBound...max(last, now).addingTimeInterval(86_400)
  }

  var showsCycleOutlook: Bool {
    CycleOutlook.isAvailable(plan: displayedPlan, profile: onboardingProfile)
  }

  func makeCycleOutlook(locale: Locale = .current) async throws -> CycleOutlookPlan {
    guard let plan = displayedPlan, let studentID = currentStudentID else {
      throw CancellationError()
    }
    let preview = isPreviewingPlan
    let currentWeek = StudentPlanSequence.cursorDay(in: plan)?.weekNumber
    let allExercises = plan.days.flatMap(\.exercises)
    let referenceDay = StudentPlanDay(
      id: plan.cycleID, date: plan.startDate, exercises: allExercises)
    async let references = exerciseReferenceSnapshot(for: referenceDay, studentID: studentID)
    let records = preview ? [] : try await planLogs(for: plan, studentID: studentID).logs
    let snapshot = try await references
    guard displayedPlan?.cycleID == plan.cycleID, isPreviewingPlan == preview else {
      throw CancellationError()
    }
    return CycleOutlook.make(
      plan: plan, catalog: exerciseCatalog, profile: onboardingProfile,
      e1RM: snapshot.suggestionE1RMByExercise, logs: records, isPreview: preview,
      currentWeek: currentWeek, locale: locale)
  }

  private func planLogs(
    for plan: StudentPlanView,
    studentID: UUID
  ) async throws -> PlanLogsSnapshot {
    if let planLogsSnapshot,
      planLogsSnapshot.cycleID == plan.cycleID,
      planLogsSnapshot.publishedAt == plan.publishedAt
    {
      return planLogsSnapshot
    }
    let records = try await readPlanLogs(for: plan, studentID: studentID)
    return cachePlanLogs(records, for: plan)
  }

  private func readPlanLogs(for plan: StudentPlanView, studentID: UUID) async throws
    -> StudentWorkoutLogs
  {
    let instant = now()
    let range = Self.planRange(for: plan, now: instant)
    if let repository = logs as? any StudentAddedLogRepository {
      // Only the current plan's upper bound advances with the UTC day after its last date.
      if plan.handoff == nil || plan.handoff?.currentPlanID == plan.cycleID,
        let last = plan.days.map(\.date).max(),
        last < PlanCalendarDayIdentity.utcCalendar.startOfDay(for: instant)
      {
        return try await repository.fetchPlanLogs(studentID: studentID, in: range)
      }
      return try await repository.fetchAllLogs(studentID: studentID, in: range)
    }
    let planned = try await logs.fetchLogs(studentID: studentID, in: range)
    return StudentWorkoutLogs(planned: planned, added: [])
  }

  @discardableResult
  private func cachePlanLogs(_ records: StudentWorkoutLogs, for plan: StudentPlanView)
    -> PlanLogsSnapshot
  {
    if logs is any StudentAddedLogRepository { addedLogs = records.added }
    let snapshot = PlanLogsSnapshot(
      cycleID: plan.cycleID, publishedAt: plan.publishedAt,
      isAuthoritative: records.isAuthoritative, logs: records.planned)
    if records.isAuthoritative || unconfirmedSettledDays.isDisjoint(with: plan.days.map(\.id)) {
      planLogsSnapshot = snapshot
    }
    return snapshot
  }

  private func mergePersistedLog(_ log: StudentSetLog) {
    displayedLogs[log.planExerciseID]?.removeAll { $0.setIndex == log.setIndex }
    displayedLogs[log.planExerciseID, default: []].append(log)
    guard var snapshot = planLogsSnapshot else { return }
    if let index = snapshot.logs.firstIndex(where: {
      $0.planExerciseID == log.planExerciseID && $0.setIndex == log.setIndex
    }) {
      snapshot.logs[index] = log
    } else {
      snapshot.logs.append(log)
    }
    planLogsSnapshot = snapshot
  }

  // Internal + nonisolated (not private): the DraftBuilding extension derives
  // the last-weight lookback window from it in a separate file, off-actor.
  nonisolated static func dayRange(
    containing date: Date,
    calendar: Calendar = WorkoutDatePolicy.deviceCalendar
  ) -> ClosedRange<Date> {
    WorkoutDatePolicy.dayRange(containing: date, calendar: calendar)
  }
}

// MARK: - Draft building & e1RM/PR side effects

@available(iOS 17.0, macOS 14.0, *)
extension TodayWorkoutViewModel {
  private func loadRangeHistory(
    day: StudentPlanDay, rows: [SetRowDraft], days: [StudentPlanDay],
    records: StudentWorkoutLogs, studentID: UUID
  ) async throws -> RangeHistory {
    var history = RangeHistory()
    let families = Set(rows.filter { RPEWeightRange.isCandidate($0) }.compactMap(\.liftFamily))
    guard !families.isEmpty else { return history }
    let sources = RPEWeightRange.HistorySources(
      day: day, days: days, records: records,
      queue: setSyncQueue?.records.filter { $0.studentID == studentID } ?? [])
    history.coachRPE = sources.todayCoachRPE
    let catalog = Dictionary(
      exerciseCatalog.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    for family in families {
      let points = try await Self.readHistory {
        try await e1rmRepo.fetchHistory(studentId: studentID, family: family)
      }
      guard let points else { continue }
      history.byLift[family] = sources.points(points, family: family) { id, stored in
        guard let exercise = catalog[id] else {
          // Offline, a logged point may be an added variation the short catalog cannot name.
          return stored?.origin == .logged && !hasLoadedExerciseCatalog ? nil : stored?.family
        }
        return resolveCompetitionFamily(exercise: exercise, onboarding: onboardingProfile)
      }
    }
    return history
  }

  func allDayWeightRange(
    for draft: SetRowDraft, ignoringResult: Bool = false
  ) -> ClosedRange<Double>? {
    guard ignoringResult || (draft.needsTrainingResult && !draft.failed),
      let family = draft.liftFamily,
      canWriteRow(draft),
      let rows = currentDrafts
    else { return nil }
    let unit = onboardingProfile?.unitPreference ?? .kg
    return RPEWeightRange.suggest(
      for: draft, today: rows, history: rangeHistory.byLift[family] ?? [], unit: unit, now: now(),
      registeredOneRMKg: onboardingProfile?.registeredOneRMKg(for: family),
      coachRPE: rangeHistory.coachRPE, addedExercises: addedRangeSources(rows))
  }

  func allDayWeightHint(for draft: SetRowDraft) -> AllDayWeightHint? {
    guard let range = allDayWeightRange(for: draft) else { return nil }
    return AllDayWeightHint(
      draft: draft, range: range, unit: onboardingProfile?.unitPreference ?? .kg)
  }

  private func addedRangeSources(_ rows: [SetRowDraft]) -> [UUID: RPEWeightRange.AddedExercise] {
    var sources: [UUID: RPEWeightRange.AddedExercise] = [:]
    let lastOrder = rows.map(\.planExerciseSortOrder).max() ?? 0
    for row in rows where row.isStudentAdded && sources[row.exerciseID] == nil {
      let exercise = exerciseCatalog.first { $0.id == row.exerciseID }
      let family = exercise.flatMap {
        resolveCompetitionFamily(exercise: $0, onboarding: onboardingProfile)
      }
      sources[row.exerciseID] = .init(family: family, order: lastOrder + 1 + sources.count)
    }
    return sources
  }

  private func percentageLiftHistory(for day: StudentPlanDay, studentID: UUID)
    async throws -> [LiftFamily: Double]
  {
    let lifts = Set(
      day.exercises.flatMap(\.prescribedSets).compactMap { set in
        set.effectivePercentageAnchor == .e1RM && set.allowsWeightSuggestion ? set.pctLift : nil
      })
    var result: [LiftFamily: Double] = [:]
    for lift in lifts {
      let points =
        try await Self.readHistory {
          try await e1rmRepo.fetchHistory(studentId: studentID, family: lift)
        } ?? []
      result[lift] = E1RMSeries.trustedSuggestionEligibleRaw(points: points, family: lift)
        .map(\.e1RMKg).max()
    }
    return result
  }

  func exerciseReferenceSnapshot(
    for day: StudentPlanDay,
    studentID: UUID
  ) async throws -> (
    references: [UUID: ExerciseReference],
    suggestionE1RMByExercise: [UUID: Double]
  ) {
    let familyByExercise = Dictionary(
      day.exercises.map {
        (
          $0.exercise.id,
          resolveCompetitionFamily(exercise: $0.exercise, onboarding: onboardingProfile)
        )
      },
      uniquingKeysWith: { first, _ in first }
    )
    let exerciseIDs = Set(day.exercises.map(\.exercise.id))
    let e1rmRepo = self.e1rmRepo
    return try await withThrowingTaskGroup(
      of: (UUID, ExerciseReference?, Double?).self
    ) { group in
      for exerciseID in exerciseIDs {
        let family = familyByExercise[exerciseID].flatMap { $0 }
        group.addTask {
          let points = try await e1rmRepo.fetchHistory(studentId: studentID, exerciseId: exerciseID)
          let displayPoints = E1RMSeries.trustedEligibleRaw(points: points, family: family)
          let selected = lastAndBest(from: displayPoints)
          let reference = ExerciseReference(
            last: selected.last.map(ExerciseReferenceSet.init(point:)),
            best: selected.best.map(ExerciseReferenceSet.init(point:))
          )
          let suggestionE1RM = E1RMSeries.trustedSuggestionEligibleRaw(
            points: points,
            family: family
          )
          .map(\.e1RMKg)
          .max()
          return (
            exerciseID,
            reference.hasValue ? reference : nil,
            suggestionE1RM
          )
        }
      }

      var references: [UUID: ExerciseReference] = [:]
      var suggestionE1RMByExercise: [UUID: Double] = [:]
      for try await (exerciseID, reference, suggestionE1RM) in group {
        if let reference {
          references[exerciseID] = reference
        }
        if let suggestionE1RM {
          suggestionE1RMByExercise[exerciseID] = suggestionE1RM
        }
      }
      return (references, suggestionE1RMByExercise)
    }
  }

  func recordE1RMPoint(
    for draft: SetRowDraft,
    log: StudentSetLog,
    studentID: UUID,
    family: LiftFamily?,
    registeredOneRMKg: Decimal?,
    occurredAt: Date? = nil
  ) async -> PRBreakthroughEvent? {
    guard !draft.isWarmup, !log.isWarmup else { return nil }
    let recorder: E1RMRecorder
    if let occurredAt {
      recorder = E1RMRecorder(e1rm: e1rmRepo, now: { occurredAt })
    } else {
      recorder = E1RMRecorder(e1rm: e1rmRepo, now: now)
    }
    return await recorder.record(
      E1RMRecorder.Input(
        studentID: studentID,
        exerciseID: draft.exerciseID,
        family: family,
        setLogID: log.id,
        weightKg: log.weightKg,
        reps: log.reps,
        rpe: log.rpe,
        coachRPE: log.coachRPE,
        completed: log.completed,
        failed: log.failed,
        registeredOneRMKg: registeredOneRMKg
      )
    )
  }

  private static func exerciseFamily(
    in plan: StudentPlanDay,
    planExerciseID: UUID,
    onboarding: OnboardingProfile?
  ) -> LiftFamily? {
    guard let exercise = plan.exercises.first(where: { $0.id == planExerciseID })?.exercise
    else { return nil }
    return resolveCompetitionFamily(exercise: exercise, onboarding: onboarding)
  }

}

// MARK: - Persist serialization
extension TodayWorkoutViewModel {
  /// The entry sheet stays alive across persists (single render branch), so a
  /// video attach and 完成本组 can overlap — chain persists so completions
  /// apply in submission order instead of racing.
  fileprivate func persist(
    rowIndex: Int, completed: Bool, failed: Bool = false, startsRestTimer: Bool = true,
    keypad: WorkoutKeypadSession? = nil
  ) async -> Bool {
    guard !pastDayIsReadOnly else { return false }
    if setSyncQueue != nil {
      let dayID = currentDay?.id
      let saved = enqueueSet(
        rowIndex: rowIndex, completed: completed, failed: failed,
        startsRestTimer: startsRestTimer, keypad: keypad)
      if saved, let dayID { await finishIfAllRecorded(dayID: dayID) }
      return saved
    }
    let previous = pendingPersist
    let interaction = exerciseInteraction
    // Queued work is only valid for the day it was submitted against: a day
    // switch reloads drafts and rowIndex would address the wrong set.
    let generation = loadGeneration
    let task = Task { [weak self] in
      _ = await previous?.value
      guard let self, self.isCurrentLoad(generation) else { return false }
      return await self.performPersist(
        rowIndex: rowIndex, completed: completed, failed: failed, generation: generation,
        startsRestTimer: startsRestTimer, interaction: interaction, keypad: keypad)
    }
    pendingPersist = task
    return await task.value
  }

  var currentDrafts: [SetRowDraft]? {
    switch state {
    case .loaded(_, let drafts), .recording(_, let drafts, _): drafts
    default: nil
    }
  }
}

// MARK: - Student-added execution (spec 092)
extension TodayWorkoutViewModel {
  private func repairStudentDerived(setID: UUID, studentID: UUID) async {
    pendingDerivedRepairs[studentID, default: []].insert(setID)
    // The ledger holds a partial count until the keypad closes, which retries this.
    guard editingFailure == nil, let repository = logs as? any StudentAddedLogRepository
    else { return }
    do {
      let revision = try await e1rmRepo.historySnapshot(
        studentId: studentID, exerciseIds: []
      ).revision
      let records = try await repository.fetchAllLogs(
        studentID: studentID, in: Date(timeIntervalSince1970: 0)...now())
      guard records.isAuthoritative else { return }
      if records.isCompleteLedger {
        guard hasLoadedExerciseCatalog else { return }
        try await StudentAddedLedgerRepair.reconcile(
          source: .init(records: records, revision: revision), studentID: studentID, days: planDays,
          catalog: exerciseCatalog,
          profile: onboardingProfile, repository: e1rmRepo)
        pendingDerivedRepairs[studentID]?.remove(setID)
        return
      }
      let replacements = StudentAddedDerivedHistory.baselines(
        records, days: planDays, catalog: exerciseCatalog, profile: onboardingProfile)
      try await StudentAddedDerivedHistory.remove(
        setID: setID, studentID: studentID, exerciseIDs: exerciseCatalog.map(\.id),
        repository: e1rmRepo, replacementBaselines: replacements)
      if let planned = records.planned.first(where: { $0.id == setID }) {
        await StudentAddedHistory.recordPlanned(
          [planned], days: planDays,
          catalog: exerciseCatalog, e1rm: e1rmRepo, profile: onboardingProfile)
      }
      if let added = records.added.first(where: { $0.id == setID }) {
        await StudentAddedHistory.record(
          [added], catalog: exerciseCatalog, e1rm: e1rmRepo, profile: onboardingProfile)
      }
      pendingDerivedRepairs[studentID]?.remove(setID)
    } catch {
      // Source writes remain successful. Retry the revision-guarded derived repair on the next load.
    }
  }

  func studentAddedInput(draft: SetRowDraft, unit: UnitPreference) -> AccessoryRow {
    let records =
      addedHistorySnapshot
      ?? StudentWorkoutLogs(planned: planLogsSnapshot?.logs ?? [], added: addedLogs)
    let previous = StudentAddedPreviousSession.find(
      draft: draft, records: records, days: planDays, calendar: calendar)
    return AccessoryRow(
      draft: draft, previous: previous.planned, unit: unit, previousAdded: previous.added)
  }

  func showAddedVideoError() { actionErrorMessage = StudentStrings.localized(.addedHasVideo) }

  /// Warm-ups share wire slots with extra sets but have their own five-row limit.
  @discardableResult
  func addWarmupSet(exerciseID: UUID) -> UUID? {
    guard !pastDayIsReadOnly,
      case .loaded(let day, let drafts) = state,
      canWrite(day),
      let exercise = day.exercises.first(where: { $0.id == exerciseID })
    else { return nil }
    let rows = drafts.filter { $0.planExerciseID == exerciseID }
    let warmups = rows.filter(\.isWarmup).sorted { $0.prescribed.setIndex < $1.prescribed.setIndex }
    guard warmups.count < 5, let first = rows.first(where: { !$0.isExtra }) else { return nil }
    let index = max(
      exercise.prescribedSets.count, (rows.map(\.prescribed.setIndex).max() ?? -1) + 1)
    var row = SetRowDraft(
      id: UUID(), planExerciseID: exerciseID, exerciseID: first.exerciseID,
      exerciseName: first.exerciseName, exerciseNameEn: first.exerciseNameEn,
      isCatalogExercise: first.isCatalogExercise, isAccessory: first.isAccessory,
      isMainLift: first.isMainLift, liftFamily: first.liftFamily,
      planExerciseSortOrder: first.planExerciseSortOrder,
      prescribed: PrescribedSet(id: UUID(), setIndex: index),
      actualWeight: warmups.last?.actualWeight,
      actualReps: warmups.last?.actualReps ?? first.actualReps)
    row.isExtra = true
    row.isWarmup = true
    return appendAdditionalRow(row, to: drafts, day: day) ? row.id : nil
  }

  func addExtraSet(exerciseID: UUID, copyLastVisible: Bool = false) {
    guard !pastDayIsReadOnly else { return }
    guard case .loaded(let day, let drafts) = state,
      canWrite(day),
      let exercise = day.exercises.first(where: { $0.id == exerciseID }),
      let row = StudentAddedRows.extra(
        exercise: exercise, drafts: drafts, copyLastVisible: copyLastVisible)
    else { return }
    appendAdditionalRow(row, to: drafts, day: day)
  }

  func addStudentExercise(_ exercise: Exercise) {
    guard let dayID = currentDay?.id else { return }
    _ = addStudentExercises([exercise], dayID: dayID)
  }

  func addStudentExercises(_ exercises: [Exercise], dayID: UUID) -> UUID? {
    guard !pastDayIsReadOnly, case .loaded(let day, let drafts) = state,
      day.id == dayID, canWrite(day), let first = exercises.first
    else { return nil }
    var ids = Set<UUID>()
    let unique = exercises.filter { ids.insert($0.id).inserted }
    guard ids.isDisjoint(with: day.exercises.map(\.exercise.id)),
      ids.isDisjoint(with: drafts.filter(\.isStudentAdded).map(\.exerciseID))
    else { return nil }
    let rows = unique.map { Self.addedDraft(exercise: $0, dayID: dayID, index: 0) }
    if let setSyncQueue {
      guard setSyncQueue.studentID == currentStudentID else { return nil }
      do {
        try setSyncQueue.storeDrafts(dayID: dayID, trainingDate: day.scheduledDate, drafts: rows)
      } catch {
        actionErrorMessage = Self.recordingErrorMessage(for: error)
        return nil
      }
    }
    cancelExerciseAdvance()
    let known = Set(exerciseCatalog.map(\.id))
    exerciseCatalog += unique.filter { !known.contains($0.id) }
    state = .loaded(plan: day, drafts: drafts + rows)
    return first.id
  }

  func revealAddedExercise(_ id: UUID) {
    guard let day = currentDay,
      currentDrafts?.contains(where: {
        $0.isStudentAdded && $0.exerciseID == id
      }) == true
    else { return }
    cancelExerciseAdvance()
    allDayExpansion[day.id] = id
    addedScrollTarget = id
    exerciseScrollTarget = id
  }

  func addStudentSet(exerciseID: UUID) {
    guard !pastDayIsReadOnly else { return }
    guard case .loaded(let day, let drafts) = state,
      canWrite(day),
      let exercise = exerciseCatalog.first(where: { $0.id == exerciseID })
    else { return }
    let rows = drafts.filter { $0.isStudentAdded && $0.exerciseID == exerciseID }
    guard !rows.isEmpty, rows.count < StudentAddedRows.limit else { return }
    var row = Self.addedDraft(
      exercise: exercise, dayID: day.id, index: (rows.map(\.prescribed.setIndex).max() ?? -1) + 1)
    row.actualWeight = rows.last?.actualWeight
    row.actualReps = rows.last?.actualReps
    appendAdditionalRow(row, to: drafts, day: day)
  }

  @discardableResult
  private func appendAdditionalRow(
    _ row: SetRowDraft, to drafts: [SetRowDraft], day: StudentPlanDay
  ) -> Bool {
    guard storeUnfilledDraft(row, day: day) else { return false }
    cancelExerciseAdvance()
    state = .loaded(plan: day, drafts: drafts + [row])
    if let currentStudentID { swipeHint.offer(rowID: row.id, studentID: currentStudentID) }
    return true
  }

  private static func addedDraft(exercise: Exercise, dayID: UUID, index: Int) -> SetRowDraft {
    // This is a local card identity, never sent as plan_exercise_id.
    var draft = SetRowDraft(
      id: UUID(), planExerciseID: exercise.id, exerciseID: exercise.id,
      exerciseName: exercise.name, exerciseNameEn: exercise.nameEn,
      isCatalogExercise: exercise.createdByCoachID == nil,
      isAccessory: exercise.isAccessory,
      liftFamily: exercise.mainLiftFamily,
      prescribed: PrescribedSet(id: UUID(), setIndex: index))
    draft.studentAddedDayID = dayID
    return draft
  }

  private func persistAdded(rowIndex: Int, completed: Bool) async
    -> Bool
  {
    guard !pastDayIsReadOnly else { return false }
    if setSyncQueue != nil {
      return enqueueSet(
        rowIndex: rowIndex, completed: completed, failed: false, startsRestTimer: true)
    }
    return await performAddedWrite(
      rowIndex: rowIndex, completed: completed)
  }

  private func performAddedWrite(rowIndex: Int, completed: Bool) async
    -> Bool
  {
    guard case .loaded(let day, let drafts) = state, drafts.indices.contains(rowIndex),
      let studentID = currentStudentID, let repository = logs as? any StudentAddedLogRepository,
      canWrite(day)
    else { return false }
    actionErrorMessage = nil
    let draft = drafts[rowIndex]
    recordingGeneration += 1
    let pinned =
      addedDatePins[day.id]?[
        draft.exerciseID]
      ?? Self.gymDate(now(), calendar: calendar)
    addedDatePins[day.id, default: [:]][draft.exerciseID] = pinned
    let log = StudentAddedSetLog(
      id: draft.loggedSetID ?? UUID(), studentID: studentID, planDayID: day.id,
      exerciseID: draft.exerciseID, setIndex: draft.prescribed.setIndex,
      loggedAt: now(), loggedDate: pinned, weightKg: draft.actualWeight,
      reps: draft.actualReps ?? 0, rpe: draft.actualRPE, actualRIR: draft.actualRIR,
      completed: completed)
    do {
      let binding = planNotices?.request?.id
      let saved = try await repository.recordAddedSet(log)
      if draft.changesResult(completed: saved.completed, failed: saved.failed) {
        planNotices?.acceptAll(studentID: studentID, binding: binding)
      }
      addedDatePins[day.id, default: [:]][draft.exerciseID] = pinned
      applyAddedRecord(saved, dayID: day.id, draftID: draft.id)
      await refreshCompletion(for: day.id, studentID: studentID)
      if draft.loggedSetID != nil {
        await repairStudentDerived(setID: saved.id, studentID: studentID)
      }
      _ = await E1RMRecorder(e1rm: e1rmRepo, now: now).record(
        E1RMRecorder.Input(
          studentID: studentID, exerciseID: draft.exerciseID, family: draft.liftFamily,
          setLogID: saved.id, weightKg: saved.weightKg, reps: saved.reps,
          rpe: saved.rpe, coachRPE: saved.coachRPE, completed: saved.completed,
          failed: saved.failed,
          registeredOneRMKg: onboardingProfile?.registeredOneRMKg(for: draft.liftFamily)))
      return true
    } catch {
      actionErrorMessage = Self.recordingErrorMessage(for: error)
      return false
    }
  }

  private func applyAddedRecord(_ saved: StudentAddedSetLog, dayID: UUID, draftID: UUID) {
    addedLogs.removeAll { $0.id == saved.id }
    addedLogs.append(saved)
    if let index = studentDraftCache[dayID]?.firstIndex(where: { $0.id == draftID }) {
      studentDraftCache[dayID]?[index].loggedSetID = saved.id
      studentDraftCache[dayID]?[index].completed = saved.completed
      studentDraftCache[dayID]?[index].failed = saved.failed
    }
    if case .loaded(let visibleDay, var current) = state, visibleDay.id == dayID,
      let index = current.firstIndex(where: { $0.id == draftID })
    {
      current[index].loggedSetID = saved.id
      current[index].completed = saved.completed
      current[index].failed = saved.failed
      state = .loaded(plan: visibleDay, drafts: current)
    }
  }

  // swiftlint:disable:next cyclomatic_complexity
  func removeStudentRow(
    id: UUID, withVideo removal: ConfirmedSetVideoRemoval? = nil,
    manager: VideoUploadManager? = nil
  ) async -> Bool {
    guard !pastDayIsReadOnly else { return false }
    if let removal, !canRemoveVideo(removal, from: id) { return false }
    if setSyncQueue != nil { return enqueueRemoval(id: id, videoID: removal?.videoID) }
    guard case .loaded(let day, let drafts) = state,
      canWrite(day), accessorySavingIDs.isEmpty,
      !accessoryBatchInFlight, let row = drafts.first(where: { $0.id == id }),
      row.isExtra || row.isStudentAdded, let studentID = currentStudentID
    else { return false }
    actionErrorMessage = nil
    accessorySavingIDs.insert(id)
    defer { accessorySavingIDs.remove(id) }
    do {
      if let loggedID = row.loggedSetID {
        try await SetSyncSender(logs: logs, videos: manager).deleteAddedSet(
          id: loggedID, studentID: studentID, videoID: removal?.videoID)
        if removal != nil { recordingGeneration += 1 }
        removeRecordedLog(loggedID)
      }
      studentDraftCache[day.id]?.removeAll { $0.id == id }
      if row.isStudentAdded {
        let visibleRows =
          currentDay?.id == day.id ? (currentDrafts ?? []).filter { $0.id != id } : []
        let remainingDrafts = visibleRows + (studentDraftCache[day.id] ?? [])
        let hasRemaining =
          remainingDrafts.contains { $0.isStudentAdded && $0.exerciseID == row.exerciseID }
          || addedLogs.contains { $0.planDayID == day.id && $0.exerciseID == row.exerciseID }
        if !hasRemaining { addedDatePins[day.id]?[row.exerciseID] = nil }
      }
      if case .loaded(let visible, var current) = state, visible.id == day.id {
        current.removeAll { $0.id == id }
        state = .loaded(plan: visible, drafts: current)
        if !current.contains(where: { $0.isStudentAdded && $0.exerciseID == row.exerciseID }) {
          addedDatePins[day.id]?[row.exerciseID] = nil
        }
      }
      if let loggedID = row.loggedSetID {
        await repairStudentDerived(setID: loggedID, studentID: studentID)
      }
      return true
    } catch {
      actionErrorMessage =
        removal == nil
        ? Self.recordingErrorMessage(for: error) : Self.videoRemovalErrorMessage(for: error)
      return false
    }
  }

  private func canRemoveVideo(_ removal: ConfirmedSetVideoRemoval, from id: UUID) -> Bool {
    guard let row = currentDrafts?.first(where: { $0.id == id }) else { return false }
    return row.isExtra && !row.isWarmup && row.loggedSetID == removal.setID
  }

  func removeStudentExercise(exerciseID: UUID) async {
    guard !pastDayIsReadOnly else { return }
    let rows = currentDrafts?.filter { $0.isStudentAdded && $0.exerciseID == exerciseID } ?? []
    for row in rows {
      guard await removeStudentRow(id: row.id) else { return }
    }
  }

  func pickerCatalog(day: StudentPlanDay, added: Set<UUID>) async -> ExercisePickerCatalog? {
    if !hasLoadedExerciseCatalog { await loadExerciseCatalog(fallbackDays: planDays) }
    guard hasLoadedExerciseCatalog, !Task.isCancelled else { return nil }
    let already = StudentStrings.localized(.addedAlreadyAdded)
    var restrictions = Dictionary(
      uniqueKeysWithValues: added.map {
        ($0, ExercisePickerRestriction(subtitle: already, message: already))
      })
    for entry in day.exercises {
      restrictions[entry.exercise.id] = .init(
        subtitle: StudentStrings.localized(.pickerInPlan),
        message: StudentStrings.localized(.addedInPlan))
    }
    let snapshot = CoachedPickerSnapshot(
      history: addedHistorySnapshot, planned: planLogsSnapshot?.logs ?? [], added: addedLogs,
      queue: setSyncQueue?.records ?? [], days: planDays, calendar: calendar,
      currentDay: currentDay?.id, drafts: currentDrafts ?? [])
    let catalog = await snapshot.catalog(exercises: exerciseCatalog, blocked: restrictions)
    return Task.isCancelled ? nil : catalog
  }

  private func loadExerciseCatalog(fallbackDays: [StudentPlanDay]) async {
    do {
      if let reader = plans as? any ExerciseCatalogReading {
        exerciseCatalog = try await reader.fetchExerciseCatalog()
      } else {
        let exercises = fallbackDays.flatMap(\.exercises).map(\.exercise)
        exerciseCatalog = exercises.reduce(into: []) { result, item in
          if !result.contains(where: { $0.id == item.id }) { result.append(item) }
        }
      }
      hasLoadedExerciseCatalog = true
    } catch {
      // Initial training already has its plan's exercises. A background catalog
      // failure must not masquerade as a failed save; explicit picker loads can retry.
      hasLoadedExerciseCatalog = false
    }
  }

  private func restoredStudentDrafts(day: StudentPlanDay, planned: [SetRowDraft]) -> [SetRowDraft] {
    var result = planned
    let grouped = Dictionary(
      grouping: addedLogs.filter { $0.planDayID == day.id }, by: \.exerciseID)
    for (exerciseID, logs) in grouped {
      let exercise = exerciseCatalog.first(where: { $0.id == exerciseID })
      let ordered = logs.sorted { $0.setIndex < $1.setIndex }
      if let date = logs.min(by: { $0.loggedAt < $1.loggedAt })?.loggedDate {
        addedDatePins[day.id, default: [:]][exerciseID] = date
      }
      for log in ordered {
        var draft =
          exercise.map { Self.addedDraft(exercise: $0, dayID: day.id, index: log.setIndex) }
          ?? SetRowDraft(
            id: log.id, planExerciseID: exerciseID, exerciseID: exerciseID,
            exerciseName: "—", isAccessory: false,
            prescribed: PrescribedSet(id: log.id, setIndex: log.setIndex))
        draft.studentAddedDayID = day.id
        draft.actualWeight = log.weightKg
        draft.actualReps = log.reps
        draft.actualRPE = log.rpe
        draft.actualRIR = log.actualRIR
        draft.completed = log.completed
        draft.failed = log.failed
        draft.loggedSetID = log.id
        result.append(draft)
      }
    }
    for cached in studentDraftCache[day.id] ?? [] {
      if let index = result.firstIndex(where: {
        $0.planExerciseID == cached.planExerciseID
          && $0.prescribed.setIndex == cached.prescribed.setIndex
          && $0.isStudentAdded == cached.isStudentAdded
      }) {
        // Retain editor identity/input, but never replace authoritative persistence flags.
        let authoritative = result[index]
        var merged = cached.exerciseName == "—" ? authoritative : cached
        merged.actualWeight = cached.actualWeight
        merged.actualReps = cached.actualReps
        merged.isRPEPlaceholder = cached.isRPEPlaceholder
        merged.actualRPE = cached.actualRPE
        merged.actualRIR = cached.actualRIR
        merged.loggedSetID = authoritative.loggedSetID
        merged.completed = authoritative.completed
        merged.failed = authoritative.failed
        merged.recordedAt = authoritative.recordedAt
        result[index] = merged
      } else if cached.loggedSetID == nil {
        result.append(cached)
      }
    }
    return result
  }

  nonisolated static func gymDate(_ now: Date, calendar: Calendar) -> String {
    var wire = Calendar(identifier: .gregorian)
    wire.timeZone = calendar.timeZone
    let date = StudentSetLog.gymDay(of: now, calendar: wire)
    let parts = wire.dateComponents([.year, .month, .day], from: date)
    let year = String(parts.year ?? 0)
    let month = String(parts.month ?? 0)
    let day = String(parts.day ?? 0)
    return year + "-" + (month.count == 1 ? "0" : "") + month
      + "-" + (day.count == 1 ? "0" : "") + day
  }
}

// MARK: - Durable local recording (spec 102)
extension TodayWorkoutViewModel {
  func connectSetSync(_ queue: SetSyncQueue) {
    guard setSyncQueue !== queue else { return }
    setSyncQueue = queue
    setSyncCompletion = SetSyncCompletionCoordinator(queue: queue)
    observeSetSync(queue)
  }

  private func observeSetSync(_ queue: SetSyncQueue) {
    let studentID = queue.studentID
    queue.completionGate.onDiscardFinishLater = { [weak self] dayID, localCompletion in
      guard let self, self.currentStudentID == studentID else { return }
      if self.retryLaterDayID == dayID { self.retryLaterDayID = nil }
      guard let localCompletion else { return }
      self.deferredCompletions[dayID] = nil
      guard let day = self.planDays.first(where: { $0.id == dayID }),
        day.completedAt == localCompletion
      else { return }
      let open = day.replacingCompletion(completedAt: nil, source: nil)
      self.planProjection = self.planProjection.map { self.replacingDay(open, in: $0) }
      self.planDays = self.planProjection?.days ?? self.planDays
      if self.currentDay?.id == dayID { self.replaceCurrentDay(open) }
      self.completionRevision += 1
    }
    if queue.completionGate.recoveryLogs == nil {
      queue.completionGate.recoveryLogs = logs as? any StudentAddedLogRepository
    }
    queue.onVideoRemovalRefused = { [weak self] record, message in
      guard let self, self.currentStudentID == record.studentID else { return false }
      if record.confirmedVideoID == nil,
        case .loaded(let day, let rows) = self.state, day.id == record.dayID
      {
        let restored = overlayPendingSets(rows, dayID: day.id, records: [record])
        if restored.count != rows.count {
          self.recordingGeneration += 1
          self.state = .loaded(plan: day, drafts: restored)
        }
      }
      guard self.actionErrorMessage == nil else { return false }
      self.actionErrorMessage = message
      return true
    }
    queue.presentVideoRemovalRefusal()
    queue.onAcknowledged = { [weak self] record, receipt in
      await self?.applySyncedSet(record, receipt: receipt)
    }
  }

  private func overlaySyncedDrafts(_ drafts: [SetRowDraft], dayID: UUID) -> [SetRowDraft] {
    guard let setSyncQueue, setSyncQueue.studentID == currentStudentID else { return drafts }
    return setSyncQueue.overlay(dayID: dayID, drafts: drafts)
  }

  private func storeUnfilledDraft(_ draft: SetRowDraft, day: StudentPlanDay) -> Bool {
    guard let setSyncQueue else { return true }
    guard !draft.hasSavedRecord, draft.isExtra || draft.isStudentAdded else { return true }
    guard setSyncQueue.studentID == currentStudentID else { return false }
    do {
      try setSyncQueue.storeDraft(dayID: day.id, trainingDate: day.scheduledDate, draft: draft)
      return true
    } catch {
      actionErrorMessage = Self.recordingErrorMessage(for: error)
      return false
    }
  }

  private func enqueueSet(
    rowIndex: Int, completed: Bool, failed: Bool, startsRestTimer: Bool,
    keypad: WorkoutKeypadSession? = nil
  ) -> Bool {
    guard let setSyncQueue, setSyncQueue.studentID == currentStudentID,
      case .loaded(let day, var drafts) = state, drafts.indices.contains(rowIndex),
      canWrite(day, row: drafts[rowIndex]),
      validateCompletion(drafts[rowIndex], completed: completed)
    else { return false }
    var draft = drafts[rowIndex]
    draft.completed = completed
    draft.failed = failed
    draft.assumed = false
    draft.filledBy = nil
    let recordedAt = now()
    draft.recordedAt = recordedAt
    let resultDate = resultDate(
      for: drafts[rowIndex], on: day, addingResult: completed || failed, at: recordedAt)
    let replacesDate =
      resultDate != nil && drafts[rowIndex].needsTrainingResult && (completed || failed)
    draft.loggedDate = resultDate ?? draft.loggedDate
    do {
      try setSyncQueue.enqueue(
        dayID: day.id, trainingDate: day.scheduledDate,
        draft: draft, recordedAt: recordedAt,
        loggedDate: (draft.isStudentAdded
          ? addedDatePins[day.id]?[draft.exerciseID]
          : draft.loggedDate
            ?? planLogsSnapshot?.logs.first(where: { $0.id == draft.loggedSetID })?.loggedDate),
        replaceLoggedDate: replacesDate, isMakeup: day.completedAt != nil)
    } catch {
      // enqueue publishes/wakes its worker only after the atomic disk write.
      actionErrorMessage = Self.recordingErrorMessage(for: error)
      return false
    }
    if drafts[rowIndex].changesResult(completed: completed, failed: failed) {
      planNotices?.acceptAll(
        studentID: setSyncQueue.studentID, binding: planNotices?.request?.id)
    }
    telemetry.logged(
      drafts[rowIndex], completed: completed, failed: failed, recorder: telemetry.capture())
    recordingGeneration += 1
    let original = drafts[rowIndex]
    drafts[rowIndex] = draft
    state = .loaded(plan: day, drafts: drafts)
    actionErrorMessage = nil
    didSaveSet(draft, replacing: original, startsRestTimer: startsRestTimer, keypad: keypad)
    return true
  }

  private func enqueueRemoval(id: UUID, videoID: UUID?) -> Bool {
    guard let setSyncQueue, setSyncQueue.studentID == currentStudentID,
      case .loaded(let day, var drafts) = state,
      canWrite(day),
      let draft = drafts.first(where: { $0.id == id }), draft.isExtra || draft.isStudentAdded
    else { return false }
    do {
      try setSyncQueue.enqueue(
        dayID: day.id, trainingDate: day.scheduledDate,
        draft: draft, recordedAt: now(), deleting: true, confirmedVideoID: videoID)
    } catch {
      actionErrorMessage = Self.recordingErrorMessage(for: error)
      return false
    }
    recordingGeneration += 1
    if videoID == nil {
      drafts.removeAll { $0.id == id }
      studentDraftCache[day.id]?.removeAll { $0.id == id }
    }
    state = .loaded(plan: day, drafts: drafts)
    return true
  }

  private func applySyncedRemoval(_ record: PendingSetRecord) async {
    guard let id = record.draft.loggedSetID else { return }
    if record.confirmedVideoID != nil {
      recordingGeneration += 1
      studentDraftCache[record.dayID]?.removeAll { $0.loggedSetID == id }
      if case .loaded(let day, let drafts) = state, day.id == record.dayID {
        state = .loaded(plan: day, drafts: drafts.filter { $0.loggedSetID != id })
      }
    }
    removeRecordedLog(id)
    await repairStudentDerived(setID: id, studentID: record.studentID)
  }

  private func removeRecordedLog(_ id: UUID) {
    heldResults = heldResults.filter { $0.value.log.id != id }
    for key in displayedLogs.keys {
      displayedLogs[key]?.removeAll { $0.id == id }
    }
    addedLogs.removeAll { $0.id == id }
    planLogsSnapshot?.logs.removeAll { $0.id == id }
    addedHistorySnapshot?.planned.removeAll { $0.id == id }
    addedHistorySnapshot?.added.removeAll { $0.id == id }
  }

  private func applySyncedSet(_ record: PendingSetRecord, receipt: SetSyncReceipt) async {
    guard currentStudentID == record.studentID else { return }
    let canonicalID: UUID?
    switch receipt {
    case .planned(let log):
      canonicalID = log.id
      let family =
        planDays.first(where: { $0.id == record.dayID }).flatMap {
          Self.exerciseFamily(
            in: $0, planExerciseID: record.draft.planExerciseID,
            onboarding: onboardingProfile)
        } ?? record.draft.liftFamily
      await applySavedSet(
        log, for: record.draft, family: family,
        registeredOneRMKg: onboardingProfile?.registeredOneRMKg(for: family),
        occurredAt: record.isMakeup == true
          ? StudentSetLog.resolvedLoggedAt(
            serverLoggedAt: record.recordedAt, loggedDate: record.loggedDate, calendar: calendar)
          : nil)
    case .added(let log):
      canonicalID = log.id
      addedLogs.removeAll { $0.id == log.id }
      addedLogs.append(log)
      if record.draft.loggedSetID != nil {
        await repairStudentDerived(setID: log.id, studentID: record.studentID)
      }
      _ = await E1RMRecorder(e1rm: e1rmRepo, now: now).record(
        E1RMRecorder.Input(
          studentID: record.studentID, exerciseID: record.draft.exerciseID,
          family: record.draft.liftFamily, setLogID: log.id,
          weightKg: log.weightKg, reps: log.reps, rpe: log.rpe, coachRPE: log.coachRPE,
          completed: log.completed, failed: log.failed,
          registeredOneRMKg: onboardingProfile?.registeredOneRMKg(for: record.draft.liftFamily)))
    case .deleted:
      await applySyncedRemoval(record)
      return
    }
    guard currentStudentID == record.studentID,
      case .loaded(let day, var drafts) = state, day.id == record.dayID,
      let index = drafts.firstIndex(where: { $0.id == record.draft.id })
    else { return }
    // Only merge the canonical identity; later taps and editor input win.
    drafts[index].loggedSetID = canonicalID
    if case .added(let log) = receipt { drafts[index].useAddedSlot(log.setIndex, dayID: day.id) }
    state = .loaded(plan: day, drafts: drafts)
    if day.completedAt == nil { await refreshCompletion(for: day.id, studentID: record.studentID) }
  }
}

// MARK: - All-day sheet (spec 107)
extension TodayWorkoutViewModel {
  private func prefillAllDayAnchors(referencing key: UUID? = nil) {
    guard case .loaded(let day, var drafts) = state else { return }
    for index in drafts.indices {
      let row = drafts[index]
      if let key, row.prescribed.refRowKey != key { continue }
      guard row.prescribed.usesAnchorWeight, !row.completed, !row.failed,
        !row.hasSavedRecord
          || (row.prescribed.tracksAutomaticWeight
            && (row.actualWeight == nil || row.actualWeight == row.allDayOriginalWeight)),
        editedDraftFields[draftIdentity(for: row)]?.contains(.weight) != true
      else { continue }
      var inputs = drafts
      inputs[index].actualWeight = nil
      drafts[index].actualWeight =
        Self.weightSuggestionOutcome(
          forSetID: row.id, in: inputs,
          currentE1RMKg: suggestionE1RM(for: row),
          registeredOneRMKg: onboardingProfile?.registeredOneRMKg(for: row.percentageFamily)
        ).suggestion?.weightKg
      // An effort-only edit saves the draft too. Keep its automatic weight live
      // without taking ownership of any manual or previously logged weight.
      if row.prescribed.tracksAutomaticWeight {
        drafts[index].allDayOriginalWeight = drafts[index].actualWeight
      }
    }
    state = .loaded(plan: day, drafts: drafts)
  }

  var completionWrites: [SetRowDraft] {
    (currentDrafts ?? []).filter {
      !$0.isBlankAddedRow && !$0.incompleteWarmup
        && !$0.completed && !$0.failed
    }
  }

  var expandedAllDayExerciseID: UUID? {
    guard let day = currentDay else { return nil }
    return allDayExpansion[day.id]
  }

  // A refresh, foreground change or modal dismissal is still the same visit.
  func enterTrainingPage() {
    guard let day = currentDay, enteredTrainingDayID != day.id else { return }
    cancelFinish()
    cancelExerciseAdvance()
    enteredTrainingDayID = day.id
    allDayExpansion[day.id] = nil
    if day.completedAt != nil {
      guard !canWrite(day), openSetCount(for: day) > 0 else { return }
      allDayExpansion[day.id] = allDaySheet.first { TrainingSetProgress($0.rows).remaining > 0 }?.id
    } else if canWrite(day) {
      allDayExpansion[day.id] = allDaySheet.first { $0.node == .current }?.id
    }
  }

  func leaveTrainingPage() {
    clearFinishedOpenSets()
    cancelExerciseAdvance()
    enteredTrainingDayID = nil
    cancelFinish()
  }

  func toggleAllDayExpansion(_ exerciseID: UUID) {
    guard let day = currentDay, !pastDayIsReadOnly || day.completedAt != nil else { return }
    lastRestSetID = nil
    cancelExerciseAdvance()
    if expandedAllDayExerciseID == exerciseID {
      allDayExpansion.removeValue(forKey: day.id)
    } else {
      allDayExpansion[day.id] = exerciseID
    }
  }

  // Added sets can be recorded through the day it was finished. Later only open prescriptions
  // are left to catch up on (spec 135).
  private func countsAddedSets(on day: StudentPlanDay) -> Bool {
    day.completedAt == nil || canWrite(day)
  }

  private var completedAllDayExerciseIDs: Set<UUID> {
    guard let day = currentDay else { return [] }
    let groups = Dictionary(grouping: currentDrafts ?? [], by: \.planExerciseID)
    return Set(
      groups.compactMap { id, rows in
        let checked = rows.first?.isStudentAdded == true ? exerciseChecks[day.id]?[id] : nil
        if checked == false && canWrite(day) { return nil }
        let work = rows.filter {
          !$0.isWarmup && !$0.isBlankAddedRow
            && (countsAddedSets(on: day) || !$0.isExtra || $0.isStudentAdded)
        }
        if work.isEmpty { return checked == true ? id : nil }
        let done = work.allSatisfy {
          !$0.needsTrainingResult && ($0.hasSavedRecord || $0.isPlanOnlyFill)
        }
        return done ? id : nil
      })
  }

  func previousAllDayEffort(for draft: SetRowDraft) -> ActualEffortMode? {
    if let mode = allDayEffortChoices[draft.exerciseID] { return mode }
    let previous = accessoryPreviousLogs[draft.planExerciseID]?.values
      .filter { $0.actualRIR != nil || $0.rpe != nil }
      .max { $0.loggedAt < $1.loggedAt }
    if let previous { return previous.actualRIR == nil ? .rpe : .rir }
    return nil
  }

  private func restoreAllDayEffortChoices(studentID: UUID) {
    allDayEffortChoices = (effortDefaults.dictionary(forKey: "meetpr.effort.\(studentID)") ?? [:])
      .reduce(into: [:]) { result, pair in
        if let id = UUID(uuidString: pair.key), let raw = pair.value as? String,
          let mode = ActualEffortMode(rawValue: raw)
        {
          result[id] = mode
        }
      }
  }

  func rememberAllDayEffort(_ mode: ActualEffortMode, for draft: SetRowDraft) {
    guard let day = currentDay, canWrite(day) || canWriteRow(draft),
      let studentID = currentStudentID
    else { return }
    allDayEffortChoices[draft.exerciseID] = mode
    effortDefaults.set(
      Dictionary(
        uniqueKeysWithValues: allDayEffortChoices.map { ($0.key.uuidString, $0.value.rawValue) }),
      forKey: "meetpr.effort.\(studentID)")
  }

  func allDayDisplayNumber(for draft: SetRowDraft) -> Int {
    let warmups = (currentDrafts ?? []).filter {
      $0.planExerciseID == draft.planExerciseID && $0.isWarmup
        && $0.prescribed.setIndex < draft.prescribed.setIndex
    }.count
    // Preserve existing extra-set gaps; only warm-up wire slots are hidden from formal numbering.
    return draft.isWarmup ? warmups + 1 : SetDisplayNumber.number(for: draft) - warmups
  }

  var allDaySheet: [AllDayExercise] {
    guard currentDay != nil else { return [] }
    return AllDayExercise.build(
      drafts: currentDrafts ?? [], collapsed: completedAllDayExerciseIDs)
  }

  func closedAllDayKeypad(canAdvance: Bool) {
    endFailureEdit()
    guard let id = automaticRepsRow else { return }
    automaticRepsRow = nil
    guard let day = currentDay else { return }
    if completionDayID == day.id, completionPhase == nil {
      allDayExpansion[day.id] = nil
      completionPhase = .celebration
    } else if canAdvance, let row = currentDrafts?.first(where: { $0.id == id }),
      !row.needsTrainingResult, expandedAllDayExerciseID == row.planExerciseID,
      completedAllDayExerciseIDs.contains(row.planExerciseID)
    {
      scheduleExerciseAdvance(after: row.planExerciseID)
    }
  }

  func cancelExerciseAdvance() {
    exerciseScrollTarget = nil
    addedScrollTarget = nil
    exerciseInteraction += 1
    exerciseAdvanceTask?.cancel()
    exerciseAdvanceTask = nil
    finishingExerciseID = nil
  }

  private func scheduleExerciseAdvance(after exerciseID: UUID) {
    guard let day = currentDay, completionPhase == nil, !isCompletionMutationInFlight else {
      return
    }
    cancelExerciseAdvance()
    finishingExerciseID = exerciseID
    exerciseAdvanceTask = Task { [weak self, exerciseAdvanceSleep] in
      await exerciseAdvanceSleep(.milliseconds(600))
      guard !Task.isCancelled, let self else { return }
      self.finishingExerciseID = nil
      self.exerciseAdvanceTask = nil
      guard self.currentDay?.id == day.id, self.expandedAllDayExerciseID == exerciseID else {
        return
      }
      self.advanceExercise(after: exerciseID, day: day)
    }
  }

  // After the day is done, only open prescriptions are left to catch up on (spec 135).
  private func nextOpenExercise(
    after index: Int, in groups: [AllDayExercise], finished: Bool
  ) -> AllDayExercise? {
    let isOpen = { (group: AllDayExercise) in
      finished ? TrainingSetProgress(group.rows).remaining > 0 : group.node != .completed
    }
    return groups.suffix(from: index + 1).first(where: isOpen)
      ?? groups.prefix(index).first(where: isOpen)
  }

  private func advanceExercise(after exerciseID: UUID, day: StudentPlanDay) {
    guard let currentDay, currentDay.id == day.id, completionPhase == nil,
      !isCompletionMutationInFlight, !pastDayIsReadOnly
    else { return }
    let groups = allDaySheet
    guard let index = groups.firstIndex(where: { $0.id == exerciseID }),
      groups[index].node == .completed
    else { return }
    let next = nextOpenExercise(after: index, in: groups, finished: currentDay.completedAt != nil)
    allDayExpansion[day.id] = next?.id
    exerciseScrollTarget = next?.id
  }

  func didCheckExerciseTitle(_ id: UUID) {
    if exerciseScrollTarget == id {
      exerciseScrollTarget = nil
      addedScrollTarget = nil
    }
  }

  // A final prescription can complete the day. Save extras first and settle only once.
  private func rowsToCheck(_ exerciseID: UUID, day: StudentPlanDay) -> [UUID] {
    (currentDrafts ?? []).filter {
      $0.planExerciseID == exerciseID && !$0.isBlankAddedRow && $0.needsTrainingResult
        && !$0.incompleteWarmup && canWrite(day, row: $0)
        && (countsAddedSets(on: day) || TrainingSetProgress.isPrescribed($0))
    }.sorted { $0.isExtra && !$1.isExtra }.map(\.id)
  }

  func showsCatchUpCheck(for group: AllDayExercise) -> Bool {
    guard let day = currentDay, openSetCount(for: day) > 0 else { return false }
    return group.node == .completed || !rowsToCheck(group.id, day: day).isEmpty
  }

  func toggleAllDayExercise(_ exerciseID: UUID) async -> Bool {
    guard let day = currentDay, !allDayWriting,
      let group = allDaySheet.first(where: { $0.id == exerciseID })
    else { return false }
    let wholeDay = canWrite(day)
    let added = group.rows.first?.isStudentAdded == true
    if group.node == .completed && !(added && wholeDay) {
      toggleAllDayExpansion(exerciseID)
      return true
    }
    let ids = rowsToCheck(exerciseID, day: day)
    guard wholeDay || !ids.isEmpty else { return false }
    cancelExerciseAdvance()
    if group.node == .completed {
      exerciseChecks[day.id, default: [:]][exerciseID] = false
      allDayExpansion[day.id] = exerciseID
      return true
    }
    allDayWriting = true
    defer { allDayWriting = false }
    let interaction = exerciseInteraction
    let operation = telemetry.operation("exercise", day: day.id)
    var changed = 0
    defer { telemetry.finish(operation, affected: changed) }
    for id in ids {
      guard currentDay?.id == day.id,
        let index = currentDrafts?.firstIndex(where: { $0.id == id }),
        let row = currentDrafts?[index],
        await saveAllDayRow(rowIndex: index, completed: true)
      else { return false }
      changed += 1
      telemetry.result(row, operation: operation, outcome: "completed")
    }
    guard currentDay?.id == day.id else { return false }
    if added {
      exerciseChecks[day.id, default: [:]][exerciseID] = true
    } else if changed > 0 {
      await finishIfAllRecorded(dayID: day.id, afterBatch: true)
    }
    if interaction == exerciseInteraction { advanceExercise(after: exerciseID, day: day) }
    inlineCompletionFeedback += 1
    return true
  }

  @discardableResult
  func saveAllDayRow(rowIndex: Int, completed: Bool = false) async
    -> Bool
  {
    guard let drafts = currentDrafts, drafts.indices.contains(rowIndex),
      canWriteRow(drafts[rowIndex])
    else { return false }
    if drafts[rowIndex].incompleteWarmup, let day = currentDay {
      return storeUnfilledDraft(drafts[rowIndex], day: day)
    }
    if drafts[rowIndex].isStudentAdded {
      return await persistAdded(
        rowIndex: rowIndex, completed: completed || drafts[rowIndex].completed)
    }
    return await persist(
      rowIndex: rowIndex, completed: completed || drafts[rowIndex].completed,
      failed: drafts[rowIndex].failed, startsRestTimer: false)
  }
}

enum FinishReminder {
  static func key(_ studentID: UUID) -> String {
    "meetpr.finishReminder.v2.\(studentID)"
  }
}

extension TodayWorkoutViewModel {
  var remindsBeforeFinishing: Bool {
    guard let currentStudentID else { return true }
    return effortDefaults.object(forKey: FinishReminder.key(currentStudentID)) as? Bool ?? true
  }

  var finishConfirmation: TrainingSetProgress? {
    guard let confirmingDayID, let day = currentDay, day.id == confirmingDayID,
      day.completedAt == nil, let rows = currentDrafts
    else { return nil }
    let progress = TrainingSetProgress(rows)
    return progress.remaining > 0 ? progress : nil
  }

  func requestFinish() async {
    guard let day = currentDay, day.completedAt == nil, !pastDayIsReadOnly, canWrite(day),
      !allDayWriting, !isCompletionMutationInFlight, completionPhase == nil,
      finishConfirmation == nil
    else { return }
    cancelExerciseAdvance()
    let progress = TrainingSetProgress(currentDrafts ?? [])
    if retriesLater(day.id) {
      if progress.done > 0 {
        _ = await completeCurrentDay(later: true)
        return
      }
      // The last result was cleared after an unsuccessful request. A blank
      // workout must go through the zero-result confirmation again.
      guard discardFinishLater(day.id) else { return }
    }
    if remindsBeforeFinishing, progress.remaining > 0 {
      confirmingDayID = day.id
    } else {
      _ = await completeCurrentDay()
    }
  }

  func cancelFinish() { confirmingDayID = nil }

  func confirmFinish(skipReminder: Bool, later: Bool = false) async {
    guard let progress = finishConfirmation, !later || progress.done > 0, let currentStudentID,
      let day = currentDay,
      canWrite(day), !pastDayIsReadOnly, !allDayWriting, !isCompletionMutationInFlight
    else { return }
    cancelFinish()
    if skipReminder && !later {
      effortDefaults.set(false, forKey: FinishReminder.key(currentStudentID))
    }
    _ = await completeCurrentDay(later: later)
  }
}

struct WarmupRoute: Hashable {
  let planID: UUID
  let dayID: UUID
}

extension TodayWorkoutViewModel {
  func connectWarmups(studentID: UUID, session: WarmupSync? = nil) {
    if warmups?.studentID == studentID, session == nil || session === warmups { return }
    warmups?.stop()
    warmupRoute = nil
    justFinishedWarmupID = nil
    let sync = session?.studentID == studentID ? session : nil
    warmups = sync ?? WarmupSync(studentID: studentID, plans: plans)
    warmups?.onRefresh = { [weak self] slot, refreshed in
      guard let self, self.currentStudentID == studentID,
        let plan = self.planProjection, plan.cycleID == slot.planID
      else { return }
      // Do not start a new day load here: its generation would cancel an
      // in-flight selection or replace the student's in-progress set input.
      self.replaceWarmups(in: plan) { day in
        guard WarmupSync.Slot(day, planID: plan.cycleID) == slot else { return day.warmup }
        return refreshed?.warmup
      }
    }
  }

  func refreshBrowsingWarmups() async {
    guard let plan = planProjection, let studentID = currentStudentID else { return }
    warmups?.retry()
    if isPreviewingPlan && (plan.daySkipEnabled || plan.days.contains { $0.skip != nil }) {
      let generation = loadGeneration
      let recording = recordingGeneration
      guard var detail = try? await plans.fetchPlan(id: plan.cycleID, studentID: studentID),
        planProjection == plan, detail.cycleID == plan.cycleID
      else { return }
      detail.handoff = plan.handoff
      _ = try? await applyPlan(
        detail, dayID: currentDay?.id, studentID: studentID, generation: generation,
        recordingGeneration: recording, onlyIfChanged: true)
      return
    }
    guard let fresh = try? await plans.freshWarmupPlan(id: plan.cycleID, studentID: studentID),
      fresh.cycleID == plan.cycleID, currentStudentID == studentID, planProjection == plan
    else { return }
    replaceWarmups(in: plan) { day in
      fresh.days.first { $0.weekNumber == day.weekNumber && $0.dayOfWeek == day.dayOfWeek }?.warmup
    }
  }

  private func replaceWarmups(
    in plan: StudentPlanView, using update: (StudentPlanDay) -> PreTrainingWarmup?
  ) {
    let updated = plan.updatingDates { day in
      var copy = day
      copy.warmup = update(day)
      return copy
    }
    planProjection = updated
    planDays = updated.days
  }

  func warmup(for day: StudentPlanDay) -> PreTrainingWarmup? {
    guard let plan = planProjection, let warmups else { return day.warmup }
    // The recording state keeps its drafts while a refresh replaces the projection.
    let latest = plan.days.first { $0.id == day.id } ?? day
    return warmups.routine(for: latest, planID: plan.cycleID)
  }

  func showWarmup(for day: StudentPlanDay) {
    guard let plan = planProjection, warmup(for: day) != nil else { return }
    warmupRoute = WarmupRoute(planID: plan.cycleID, dayID: day.id)
  }

  func warmupDay(for route: WarmupRoute) -> StudentPlanDay? {
    guard let plan = planProjection, plan.cycleID == route.planID else { return nil }
    return plan.days.first { $0.id == route.dayID }
  }

  func finishWarmup() {
    guard let route = warmupRoute, let day = warmupDay(for: route),
      let warmups, let routine = warmup(for: day), routine.doneAt == nil
    else { return }
    guard warmups.finish(day, planID: route.planID) else { return }
    justFinishedWarmupID = day.id
    warmupRoute = nil
  }
}

extension TodayWorkoutViewModel {
  var weekDays: [StudentPlanDay] {
    let days = displayedPlan?.days ?? planDays
    guard days.contains(where: { $0.skip != nil }) else { return days }
    return days.map { day in
      var day = day
      if skipStatus(for: day.id) == nil { day.skip = nil }
      return day
    }
  }

  var isSkipDemo: Bool { (plans as? InMemoryStudentPlanRepository)?.demoDaySkip == true }

  private func hasQueuedSet(_ id: UUID) -> Bool {
    setSyncQueue?.studentID == currentStudentID
      && setSyncQueue?.records.contains {
        $0.dayID == id && $0.draftOnly != true && !$0.deleting
      } == true
  }

  private func resolvingLocalSkips(in plan: StudentPlanView) -> StudentPlanView {
    guard plan.days.contains(where: { $0.skip != nil }) else { return plan }
    return plan.updatingDates { day in
      var day = day
      if day.skip != nil && self.hasRecords(on: day) { day.skip = nil }
      return day
    }
  }

  private func hasRecords(on day: StudentPlanDay) -> Bool {
    if day.id == currentDay?.id && currentDrafts?.contains(where: \.hasSavedRecord) == true {
      return true
    }
    if hasQueuedSet(day.id) { return true }
    return addedLogs.contains { $0.planDayID == day.id }
      || day.exercises.contains { displayedLogs[$0.id]?.isEmpty == false }
  }

  func skipStatus(for dayID: UUID) -> DaySkip.Status? {
    guard let day = planDays.first(where: { $0.id == dayID }), let status = day.skip?.status,
      day.completedAt == nil, status == .approved || planProjection?.daySkipEnabled == true,
      !hasRecords(on: day)
    else { return nil }
    return status
  }

  func daySkipAction(bound: Bool, at instant: Date? = nil) -> DaySkipAction? {
    guard bound, let day = currentDay,
      day.completedAt == nil, day.exercises.contains(where: { !$0.prescribedSets.isEmpty }),
      !hasRecords(on: day)
    else { return nil }
    if day.skip?.status == .approved {
      return browsingPastPlan && planProjection?.publishedAt == nil ? nil : .restore
    }
    guard navigationCount == 0, !browsingPastPlan, planProjection?.daySkipEnabled == true else {
      return nil
    }
    if day.skip?.status == .pending { return .withdraw }
    let today = StudentSetLog.gymDay(of: instant ?? now(), calendar: calendar)
    let date = displayedPlan?.days.first { $0.id == day.id }?.date ?? day.date
    let offset = PlanCalendarDayIdentity.dayOffset(
      fromPlanDate: date, toSelectedDate: today, selectedCalendar: calendar)
    return day.id == defaultDayID || (offset ?? -1) >= 0 ? .request : nil
  }

  func beginDaySkip() {
    guard daySkipAction(bound: true) == .request, let day = currentDay else { return }
    let displayed = displayedPlan?.days.first { $0.id == day.id } ?? day
    skipSession.open(displayed)
  }

  func submitDaySkip(coach: String) async {
    guard let student = currentStudentID, let repository = plans as? any DaySkipRepository,
      let day = skipSession.draft?.day, day.id == currentDay?.id
    else { return }
    let result = await skipSession.send(using: repository, student: student)
    await applySkip(
      result, day: day, student: student,
      toast: StudentStrings.replacing(.skipSent, values: [coach]))
  }

  func removeDaySkip() async {
    guard let student = currentStudentID, let repository = plans as? any DaySkipRepository,
      let day = currentDay, let action = daySkipAction(bound: true), action != .request
    else { return }
    let result = await skipSession.remove(using: repository, student: student, dayID: day.id)
    await applySkip(
      result, day: day, student: student,
      toast: StudentStrings.localized(action == .restore ? .skipRestored : .skipWithdrawn))
  }

  private func applySkip(
    _ result: DaySkipSession.Outcome, day: StudentPlanDay, student: UUID, toast: String
  ) async {
    guard currentStudentID == student, let plan = planProjection,
      plan.days.contains(where: { $0.id == day.id })
    else { return }
    switch result {
    case .failure: return
    case .refresh:
      // A set may have arrived from another device without changing publishedAt.
      skipConflictDayID = day.id
      planLogsSnapshot = nil
      await refreshCurrentPlan(dayID: currentDay?.id, studentID: student)
      if currentStudentID == student { skipSession.toast = StudentStrings.localized(.skipChanged) }
    case .saved(let skip):
      beginPlanLoad()
      applyPlanProjection(plan.settingSkip(skip, for: day.id), restoringPastDay: skip == nil)
      skipSession.toast = toast
      if skip?.status == .approved { await returnToCurrentPlan() }
    }
  }

  func demoDecision(_ status: DaySkip.Status) async {
    guard let repo = plans as? InMemoryStudentPlanRepository, repo.demoDaySkip,
      let student = currentStudentID, let day = currentDay
    else { return }
    try? await repo.decideSkip(status, dayID: day.id, studentID: student)
    await refreshCurrentPlan(dayID: day.id, studentID: student)
  }

  private func newlyApproved(in plan: StudentPlanView) -> String? {
    guard let currentDay, currentDay.skip?.status != .approved, !hasRecords(on: currentDay),
      plan.days.contains(where: { $0.id == currentDay.id && $0.skip?.status == .approved })
    else { return nil }
    let week = plan.days.filter { $0.weekNumber == currentDay.weekNumber }
    let number = StudentPlanSequence.dayNumbers(inWeek: week)[currentDay.id] ?? 1
    return StudentStrings.replacing(.skipSkipped, values: ["D\(number)"])
  }
}

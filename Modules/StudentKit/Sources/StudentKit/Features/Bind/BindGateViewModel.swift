import CoreModels
import Foundation
import Observation
import RepositoryContracts

public enum BindGateState: Equatable, Sendable {
  case loading
  case needsCode(prefillDisplayName: String?, notice: BindNotice?)
  /// → 032 wizard (rendered through the injected onboarding flow builder).
  case needsOnboarding(PendingBindCode)
  case pendingAcceptance(BindRequest)
  /// Accepted into a live evaluation period (skipEvaluation == false && the
  /// period is uncompleted) → the single-page EvaluationPeriodView replaces
  /// the 5 tabs (spec 033 §11, D6). Unreachable while
  /// `BindGateViewModel.evaluationSealed` is true (2026-07-13 beta seal).
  case evaluationActive(BindRequest, EvaluationPeriod)
  /// → 5-tab main content.
  case bound(BindRequest)
  case welcome(BindRequest)
  /// `mine` fetch failed → full-screen retry. Never falls through to the
  /// 5 tabs: an unbound student in the main UI sees misleading empty plans
  /// (spec 031 risk 3).
  case failed
}

/// Result of 032's complete→bind handoff, reported back through the wizard's
/// onCompleted callback so the gate lands on the exact state the contract
/// table specifies (spec 031 §技术要求 / 032 §6) without a duplicate POST.
public enum BindHandoffOutcome: Equatable, Sendable {
  case savedForLater
  /// 201 — stash cleared, go straight to pending acceptance.
  case requestSent(BindRequest)
  /// INVITE_CODE_INVALID — stash cleared, back to enter-code with prefill.
  case invalidCode(displayName: String)
  /// already-pending / already-bound / no stash — reload `mine` to converge.
  case needsReload
}

@Observable
@MainActor
public final class BindGateViewModel {
  public private(set) var state: BindGateState = .loading
  /// Advances only when a request observed as pending becomes accepted during
  /// this gate lifetime. Cold-start restoration of an already accepted bond
  /// deliberately leaves this at zero.
  public private(set) var acceptanceRevision = 0

  let firstRun: BindFirstRunExperience

  private let defaults: UserDefaults
  public private(set) var isUnbinding = false
  /// Binding being self-ended now; a refresh before the POST reply must stay silent.
  private var unbindingRequestID: UUID?
  private let bind: any BindRepository
  private let stash: any PendingBindCodeStoring
  private let isOnboardingComplete: @Sendable () async -> Bool
  private let studentId: UUID
  /// Evaluation routing source (spec 033 §11); nil keeps the pre-033
  /// behavior (accepted → straight to the 5 tabs).
  private let evaluations: (any EvaluationRepository)?
  private let willApplyBindingChange:
    @MainActor @Sendable (_ oldCoachID: UUID?, _ newCoachID: UUID?) async -> Void
  /// Orders overlapping `load()` / `refresh()` fetches so the newest wins,
  /// rather than whichever happens to return last.
  private var fetchGeneration: UInt64 = 0
  private let pollingSleep: @Sendable (Duration) async throws -> Void
  private let offlineRecovery: BindOfflineRecovery?

  public init(
    studentId: UUID,
    bind: any BindRepository,
    stash: any PendingBindCodeStoring,
    isOnboardingComplete: @escaping @Sendable () async -> Bool,
    evaluations: (any EvaluationRepository)? = nil,
    firstRunDefaults: UserDefaults = .standard,
    hasCachedTraining: (@MainActor @Sendable () async -> Bool)? = nil,
    pollingSleep: @escaping @Sendable (Duration) async throws -> Void = {
      try await Task.sleep(for: $0)
    },
    willApplyBindingChange:
      @escaping @MainActor @Sendable (
        _ oldCoachID: UUID?, _ newCoachID: UUID?
      ) async -> Void = { _, _ in }
  ) {
    self.defaults = firstRunDefaults
    self.firstRun = BindFirstRunExperience(studentID: studentId, defaults: firstRunDefaults)
    self.studentId = studentId
    self.bind = bind
    self.stash = stash
    self.isOnboardingComplete = isOnboardingComplete
    self.evaluations = evaluations
    self.pollingSleep = pollingSleep
    self.offlineRecovery = hasCachedTraining.map {
      BindOfflineRecovery(studentID: studentId, defaults: firstRunDefaults, hasCachedTraining: $0)
    }
    self.willApplyBindingChange = willApplyBindingChange
  }

}

extension BindGateViewModel {
  private var selfUnboundKey: String { "meetpr.bind.selfUnbound.\(studentId.uuidString)" }

  private func unboundNotice(for request: BindRequest?) -> BindNotice? {
    if let request,
      request.id == unbindingRequestID
        || defaults.string(forKey: selfUnboundKey) == request.id.uuidString
    {
      return nil
    }
    return Self.notice(for: request)
  }

  public func unbind(requestID: UUID) async throws {
    guard case .bound(let request) = state, request.id == requestID, !isUnbinding else { return }
    isUnbinding = true
    unbindingRequestID = requestID
    defer { (isUnbinding, unbindingRequestID) = (false, nil) }
    try await bind.unbind()
    defaults.set(request.id.uuidString, forKey: selfUnboundKey)
    guard case .bound(let current) = state, current.id == requestID else { return }
    fetchGeneration &+= 1
    offlineRecovery?.remember(nil)
    stash.clear(studentId: studentId)
    await apply(.needsCode(prefillDisplayName: nil, notice: nil), generation: fetchGeneration)
  }

  public func load() async {
    fetchGeneration &+= 1
    let generation = fetchGeneration
    let candidate = await fetchCandidateState()
    await apply(candidate, generation: generation)
  }

  private func fetchCandidateState() async -> BindGateState {
    let generation = fetchGeneration
    let mine: BindRequest?
    do {
      mine = try await bind.myBindRequest()
      guard generation == fetchGeneration else { return state }
      offlineRecovery?.remember(mine)
    } catch {
      if error.isTaskCancellation || generation != fetchGeneration { return state }
      offlineRecovery?.invalidateIfUnauthorized(error)
      if let cached = await offlineRecovery?.restore(after: error) {
        return await boundState(for: cached)
      }
      return .failed
    }

    switch mine?.status {
    case .accepted:
      if let mine { return await boundState(for: mine) }
    case .pending:
      if let mine { return .pendingAcceptance(mine) }
    case .none, .rejected, .expired, .cancelled:
      return await resolveUnbound(latest: mine)
    }
    return .failed
  }

  /// 2026-07-13 (David): the evaluation period is sealed for beta — accepted
  /// students route straight to the 5 tabs even when a legacy uncompleted
  /// period exists (defer ≠ delete; spec 033 code stays dormant). Flip to
  /// false to restore the spec 033 §11 evaluation sub-route below.
  private static let evaluationSealed = true

  /// Accepted → `.bound` while sealed (above). Unsealed behavior
  /// (spec 033 §11): a live (uncompleted) evaluation period shows the
  /// single-page state; no period / completed → the 5 tabs. A fetch failure
  /// must NOT fold into `.bound` — that would let an in-evaluation student
  /// through to the 5 tabs on a network blip (Codex review P1) — so it
  /// lands on the full-screen retry like the `mine` fetch above.
  private func boundState(for request: BindRequest) async -> BindGateState {
    if Self.evaluationSealed {
      return .bound(request)
    }
    guard !request.skipEvaluation, let evaluations else {
      return .bound(request)
    }
    let evaluation: EvaluationPeriod?
    do {
      evaluation = try await evaluations.fetchMyEvaluation()
    } catch {
      if error.isTaskCancellation { return state }
      return .failed
    }
    guard let evaluation, evaluation.completedAt == nil else {
      return .bound(request)
    }
    return .evaluationActive(request, evaluation)
  }

  /// Soft refresh for the pending page (pull-to-refresh / scenePhase): only
  /// reloads when the gate is already past `.loading`.
  public func refresh() async {
    guard state != .loading else { return }
    // Single-flight by generation: a foreground refresh, a 403-triggered
    // refresh and a pull-to-refresh can overlap, and without this the slowest
    // fetch wins simply by returning last — republishing a coach the user has
    // already moved away from.
    fetchGeneration &+= 1
    let generation = fetchGeneration
    let candidate = await fetchCandidateState()
    await apply(candidate, generation: generation)
  }

  /// Dashboard refreshes must not replace a usable bound screen on a transient failure.
  public func refreshFirstRun() async {
    switch state {
    case .bound, .welcome: break
    default: return
    }
    fetchGeneration &+= 1
    let generation = fetchGeneration
    let candidate = await fetchCandidateState()
    guard candidate != .failed else { return }
    await apply(candidate, generation: generation)
  }

  /// The pending page owns this task and cancels it on disappearance or when
  /// the scene stops being active. No timer survives behind another screen.
  public func pollPendingAcceptance() async {
    while case .pendingAcceptance = state, !Task.isCancelled {
      do {
        try await pollingSleep(.seconds(30))
      } catch {
        return
      }
      guard !Task.isCancelled, case .pendingAcceptance = state else { return }
      fetchGeneration &+= 1
      let generation = fetchGeneration
      let candidate = await fetchCandidateState()
      // A background check must not evict the waiting page on a transient
      // transport failure. Keep waiting and retry on the next interval.
      guard !Task.isCancelled else { return }
      if candidate != .failed {
        await apply(candidate, generation: generation)
      }
    }
  }

  // MARK: - Enter-code page callbacks

  public func handleSubmitted(_ outcome: EnterCodeViewModel.SubmitOutcome) async {
    // Authoritative local transitions must also invalidate fetches in flight,
    // or a pending snapshot taken before this can land afterwards and undo it.
    fetchGeneration &+= 1
    switch outcome {
    case .requestSent(let request):
      offlineRecovery?.remember(nil)
      // A 201 ends any stash lifecycle: a stale code left by an earlier
      // transport failure must never ghost-resubmit later (Codex P1).
      stash.clear(studentId: studentId)
      state = .pendingAcceptance(request)
    case .stashedForOnboarding(let pending):
      state = .needsOnboarding(pending)
    case .needsReload:
      await load()
    }
  }

  // MARK: - Wizard handoff callback (032 → 031 contract)

  public func handleHandoff(_ outcome: BindHandoffOutcome) async {
    fetchGeneration &+= 1
    switch outcome {
    case .requestSent(let request):
      offlineRecovery?.remember(nil)
      state = .pendingAcceptance(request)
    case .savedForLater:
      state = .needsCode(
        prefillDisplayName: stash.peek(studentId: studentId)?.displayName, notice: nil)
    case .invalidCode(let displayName):
      state = .needsCode(prefillDisplayName: displayName, notice: .invalidCode)
    case .needsReload:
      await load()
    }
  }

  public func continueFromWelcome() {
    guard case .welcome(let request) = state else { return }
    firstRun.continueFromWelcome()
    state = .bound(request)
  }

  // MARK: - Pending page callbacks

  public func handleCancelled() {
    fetchGeneration &+= 1
    offlineRecovery?.remember(nil)
    stash.clear(studentId: studentId)
    state = .needsCode(prefillDisplayName: nil, notice: nil)
  }

  // MARK: - Unbound resolution (cold-start resume included, spec 031 §6)

  private func resolveUnbound(latest: BindRequest?) async -> BindGateState {
    guard let pending = stash.peek(studentId: studentId) else {
      return .needsCode(prefillDisplayName: nil, notice: unboundNotice(for: latest))
    }

    guard await isOnboardingComplete() else {
      return .needsCode(prefillDisplayName: pending.displayName, notice: Self.notice(for: latest))
    }

    // Stash + onboarding complete → auto-resubmit (the 032 handoff's
    // network-failure retry path).
    do {
      let request = try await bind.submitBindRequest(
        code: pending.code, displayName: pending.displayName)
      stash.clear(studentId: studentId)
      return .pendingAcceptance(request)
    } catch BindRequestError.invalidCode {
      stash.clear(studentId: studentId)
      return .needsCode(prefillDisplayName: pending.displayName, notice: .invalidCode)
    } catch BindRequestError.alreadyPending, BindRequestError.alreadyBound {
      // Server already advanced; one re-read converges. The stash survives,
      // but the next resolveUnbound only runs after the bond dissolves —
      // and an invalid stale code then resolves through `.invalidCode`.
      return await candidateAfterConflict()
    } catch {
      if error.isTaskCancellation { return state }
      // Transport failure: keep the stash, surface a neutral notice; the
      // next load retries automatically.
      return .needsCode(prefillDisplayName: pending.displayName, notice: .network)
    }
  }

  /// One non-recursive re-read after already-pending / already-bound: maps
  /// the now-authoritative server state directly (avoids load() → resolve →
  /// submit ping-pong).
  private func candidateAfterConflict() async -> BindGateState {
    let generation = fetchGeneration
    let mine: BindRequest?
    do {
      mine = try await bind.myBindRequest()
      guard generation == fetchGeneration else { return state }
      offlineRecovery?.remember(mine)
    } catch {
      if error.isTaskCancellation || generation != fetchGeneration { return state }
      offlineRecovery?.invalidateIfUnauthorized(error)
      if let cached = await offlineRecovery?.restore(after: error) {
        return await boundState(for: cached)
      }
      return .failed
    }

    switch mine?.status {
    case .accepted:
      if let mine {
        stash.clear(studentId: studentId)
        return await boundState(for: mine)
      }
    case .pending:
      if let mine {
        stash.clear(studentId: studentId)
        return .pendingAcceptance(mine)
      }
    case .none, .rejected, .expired, .cancelled:
      return .needsCode(prefillDisplayName: nil, notice: unboundNotice(for: mine))
    }
    return .failed
  }

  private func apply(_ candidate: BindGateState, generation: UInt64) async {
    guard generation == fetchGeneration else {
      return
    }
    let oldState = state
    let oldCoachID = Self.activeCoachID(in: oldState)
    let newCoachID = Self.activeCoachID(in: candidate)
    if oldCoachID != newCoachID {
      await willApplyBindingChange(oldCoachID, newCoachID)
      // Cleanup suspended us; a newer fetch may have landed meanwhile and this
      // candidate is now stale.
      guard generation == fetchGeneration else {
        return
      }
    }
    if case .bound(let request) = candidate {
      firstRun.update(request)
      state = firstRun.showsWelcome ? .welcome(request) : candidate
    } else {
      firstRun.update(nil)
      state = candidate
    }
    if case .pendingAcceptance = oldState, case .bound = candidate {
      acceptanceRevision += 1
    }
  }

}

extension BindGateViewModel {
  private static func activeCoachID(in state: BindGateState) -> UUID? {
    switch state {
    case .bound(let request), .welcome(let request): request.coachId
    case .loading, .needsCode, .needsOnboarding, .pendingAcceptance,
      .evaluationActive, .failed:
      nil
    }
  }
}

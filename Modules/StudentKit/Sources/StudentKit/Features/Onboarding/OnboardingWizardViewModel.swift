import Analytics
import CoreModels
import Foundation
import Observation
import RepositoryContracts

@Observable
@MainActor
public final class OnboardingWizardViewModel {
  /// Post-complete handoff phase (spec 032 §6 transition page): only the
  /// network-failure branch needs interaction ([重试发送]).
  public enum Phase: Equatable, Sendable {
    case loading
    case editing
    /// Profile completed on the server; bind handoff running.
    case completing
    /// Handoff transport failure — stash kept, retry button shown. A cold
    /// start converges via BindGate's auto-resubmission.
    case handoffFailed
  }

  public private(set) var phase: Phase = .loading
  public private(set) var step = 1
  public var draft = OnboardingDraft()
  /// Non-blocking step-PUT failure banner (D6: the pre-complete full PUT is
  /// the catch-all, so a failed step save never blocks 下一步).
  public private(set) var saveBanner: String?
  public private(set) var isCompleting = false
  private var isWithdrawing = false
  /// snake_case wire names from the 422 envelope; step views highlight
  /// their own fields (D12).
  public private(set) var highlightedFields: Set<String> = []
  public private(set) var usedDraftResume = false

  private let repo: any OnboardingRepository
  private let draftStore: LocalOnboardingDraftStore
  private let bind: any BindRepository
  private let stash: any PendingBindCodeStoring
  private let studentId: UUID
  private var enteredWithoutConsent = false
  private let onCompleted: (BindHandoffOutcome) async -> Void
  private let now: @Sendable () -> Date

  public init(
    studentId: UUID,
    repo: any OnboardingRepository,
    draftStore: LocalOnboardingDraftStore,
    bind: any BindRepository,
    stash: any PendingBindCodeStoring,
    onCompleted: @escaping (BindHandoffOutcome) async -> Void,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.studentId = studentId
    self.repo = repo.scoped(to: studentId)
    self.draftStore = draftStore
    self.bind = bind
    self.stash = stash
    self.onCompleted = onCompleted
    self.now = now
  }

  public var isLastStep: Bool { step == OnboardingDraft.stepCount }

  public var canAdvance: Bool { draft.isStepComplete(step) }

  /// Server profile + local draft → merged working copy, resume at the
  /// first incomplete step (D6).
  public func load() async {
    phase = .loading
    var server: OnboardingProfile?
    // A successful fetch returning nil is the 404 "never filled in" state, an
    // explicit "no consent". A thrown error leaves the consent state unknown.
    var serverAnswered = false
    do {
      server = try await repo.fetchProfile(studentId: studentId)
      serverAnswered = true
    } catch {
      server = nil
    }
    // Already completed server-side (e.g. the gate's completion probe hit a
    // transient failure and routed here anyway): re-entering edit mode would
    // end in a fullPatch carrying locked 1RM fields → ONE_RM_LOCKED. Run the
    // handoff directly instead (Codex P1).
    if let server, server.completedAt != nil {
      await draftStore.clear(studentId: studentId)
      phase = .completing
      await runHandoff()
      return
    }
    let local = await draftStore.load(studentId: studentId)
    usedDraftResume = local != nil
    draft = OnboardingDraft.merged(server: server, local: local)
    if serverAnswered && server == nil { draft.competitionEvent = nil }
    await restoreInjuryConsent(from: server, serverAnswered: serverAnswered)
    step = draft.resumeStep
    phase = .editing
  }

  /// 下一步: gate on required fields, persist locally, best-effort PUT of
  /// the current step's fields (failure → banner, never blocks).
  public func advance() async {
    guard canAdvance, !isLastStep else { return }
    draft.furthestStep = max(draft.furthestStep, step + 1)
    await persistStep()
    step += 1
  }

  public func back() {
    guard step > 1 else { return }
    step -= 1
  }

  /// 保存并退出: local draft + best-effort PUT; the caller dismisses.
  public func saveAndExit() async {
    guard !isWithdrawing else { return }
    await persistStep()
    await onCompleted(.savedForLater)
  }

  func setInjuryConsentChecked(_ checked: Bool) async {
    guard !isWithdrawing, !isCompleting, checked != draft.injuryConsentChecked else { return }
    guard !checked, draft.grantedInThisWizard == true else {
      draft.injuryConsentChecked = checked
      return
    }

    isWithdrawing = true
    defer { isWithdrawing = false }
    saveBanner = nil
    do {
      try Task.checkCancellation()
      try await repo.deleteInjuryConsent(reason: .withdraw)
      draft.grantedInThisWizard = nil
      draft.injuryConsentChecked = false
      try await saveDraftLocally()
    } catch {
      saveBanner = StudentStrings.localized(.myProfileViewModel002)
    }
  }

  /// 完成,开始训练! (spec 032 §6)
  public func complete() async {
    guard !isCompleting, !isWithdrawing else { return }
    isCompleting = true
    defer { isCompleting = false }
    saveBanner = nil
    highlightedFields = []

    // 1. Catch-all full PUT (D6) — backfills anything a failed step PUT
    //    dropped. Unlike step PUTs this one must succeed before complete.
    do {
      try await saveCompleteDraft()
    } catch OnboardingError.oneRMLocked {
      saveBanner = StudentStrings.localized(.onboardingWizardViewModel001)
      return
    } catch is CocoaError {
      saveBanner = StudentStrings.localized(.myProfileViewModel002)
      return
    } catch {
      guard !error.isTaskCancellation else { return }
      saveBanner = StudentStrings.localized(.onboardingWizardViewModel002)
      return
    }

    // 2. Server completion gate.
    do {
      try Task.checkCancellation()
      _ = try await repo.complete()
      try Task.checkCancellation()
    } catch OnboardingError.incomplete(let missingFields) {
      highlightedFields = Set(missingFields)
      if let field = Self.analyticsField(for: missingFields.first) {
        Analytics.shared.validationError(flow: .onboarding, field: field)
      }
      if let target = OnboardingDraft.earliestStep(forMissingFields: missingFields) {
        step = target
      }
      return
    } catch {
      guard !error.isTaskCancellation else { return }
      saveBanner = StudentStrings.localized(.onboardingWizardViewModel003)
      return
    }

    await draftStore.clear(studentId: studentId)
    Analytics.shared.onboardingCompleted(
      filledStepCount: (1...OnboardingDraft.stepCount).filter { draft.isStepComplete($0) }.count,
      usedDraftResume: usedDraftResume)
    await runHandoff()
  }

  /// [重试发送] on the transition page.
  public func retryHandoff() async {
    await runHandoff()
  }

  // MARK: - Bind handoff (031↔032 contract, spec 032 §6 decision tree)

  private func runHandoff() async {
    phase = .completing
    guard let pending = stash.peek(studentId: studentId) else {
      // Reinstall / stash lost: gate reloads and lands on enter-code.
      await onCompleted(.needsReload)
      return
    }

    do {
      let request = try await bind.submitBindRequest(
        code: pending.code, displayName: pending.displayName)
      Analytics.shared.bindCoachAction(.submitted)
      stash.clear(studentId: studentId)
      await onCompleted(.requestSent(request))
    } catch BindRequestError.invalidCode {
      // Onboarding stays completed server-side: re-entering a fresh code
      // resubmits immediately, never re-runs the wizard (031 D1).
      stash.clear(studentId: studentId)
      await onCompleted(.invalidCode(displayName: pending.displayName))
    } catch BindRequestError.alreadyPending, BindRequestError.alreadyBound {
      await onCompleted(.needsReload)
    } catch {
      phase = .handoffFailed
    }
  }

  // MARK: - Persistence helpers

  private func restoreInjuryConsent(
    from server: OnboardingProfile?, serverAnswered: Bool
  ) async {
    let status: InjuryConsent.Status?
    if !serverAnswered {
      status = nil
    } else if let server {
      status = server.userId == studentId ? server.recordedInjuryConsentStatus : nil
    } else {
      status = InjuryConsent.Status.none
    }
    enteredWithoutConsent = status == InjuryConsent.Status.none
    guard draft.grantedInThisWizard == true else { return }

    // The server answered without a consent decision (a backend without
    // spec 126): there is no grant to withdraw there, so drop the marker
    // rather than sending a DELETE it cannot serve.
    let legacyResponse = serverAnswered && server != nil && status == nil
    // A DELETE may have committed without its response reaching the app.
    if enteredWithoutConsent || status == .pending || legacyResponse {
      draft.grantedInThisWizard = nil
      if enteredWithoutConsent || legacyResponse { draft.injuryConsentChecked = false }
      do {
        try await saveDraftLocally()
      } catch {
        saveBanner = StudentStrings.localized(.myProfileViewModel002)
      }
      return
    }
    // This wizard created the grant from a none snapshot, so a retry keeps
    // that provenance. Only an explicit granted answer restores the checkbox;
    // with the state unknown the box stays unchecked and completion withdraws
    // first, so a lost DELETE response can never lead to a silent re-grant.
    enteredWithoutConsent = true
    draft.injuryConsentChecked = status == .granted
  }

  private func saveCompleteDraft() async throws {
    // Confirm that the account draft is writable before creating a revocable grant.
    if draft.injuryConsentChecked && enteredWithoutConsent {
      try await saveDraftLocally()
    } else {
      try? await saveDraftLocally()
    }
    try Task.checkCancellation()
    var patch = draft.fullPatch()
    if draft.injuryConsentChecked {
      try await repo.grantInjuryConsent()
      if enteredWithoutConsent {
        draft.grantedInThisWizard = true
        try await saveDraftLocally()
      }
    } else {
      if draft.grantedInThisWizard == true {
        // The grant this wizard created may still be live (unknown state after
        // a restart). DELETE is idempotent and only touches data from this run.
        try await repo.deleteInjuryConsent(reason: .withdraw)
        draft.grantedInThisWizard = nil
        try? await saveDraftLocally()
        try Task.checkCancellation()
      }
      // Never upload a restored draft or erase pending data without a decision.
      patch.injuryNotes = .absent
      patch.injuryAreas = .absent
    }
    try Task.checkCancellation()
    _ = try await repo.upsert(patch)
  }

  private func persistStep() async {
    try? await saveDraftLocally()
    do {
      var patch = draft.patch(forStep: step)
      patch.injuryNotes = .absent
      patch.injuryAreas = .absent
      let profile = try await repo.upsert(patch)
      // A new account can have no GET profile until its first step is saved.
      draft.competitionEvent = profile.competitionEvent.map { draft.competitionEvent ?? $0 }
      saveBanner = nil
    } catch {
      saveBanner = StudentStrings.localized(.onboardingWizardViewModel004)
    }
  }

  private func saveDraftLocally() async throws {
    draft.savedAt = now()
    try await draftStore.save(draft.localSnapshot, studentId: studentId)
  }

  private static func analyticsField(for wireName: String?) -> AnalyticsField? {
    guard let wireName else { return nil }
    if wireName.contains("weight") { return .bodyweight }
    if wireName.contains("competition") { return .competitionDate }
    if wireName.contains("goal") || wireName.contains("muscle") { return .goal }
    if wireName.contains("training") || wireName.contains("experience") { return .experience }
    return nil
  }
}

import CoreModels
import Foundation
import Observation
import RepositoryContracts

@Observable
@MainActor
public final class MyProfileViewModel {
  public enum State: Equatable, Sendable {
    case idle
    case loading
    case loaded(OnboardingProfile)
    /// 404 — profile never filled (self-train scenario, spec 032 D10):
    /// the nine-card section shows the unlock placeholder.
    case empty
    case failed
  }

  public private(set) var state: State = .idle
  public private(set) var isFailed = false
  private(set) var isSaving = false
  public private(set) var saveError: String?
  var injurySavedMessage: String?
  private(set) var injuryDraftUnsaved = false
  private(set) var injuryError: String?

  private let repo: any OnboardingRepository
  private let studentId: UUID
  private var loadRevision = 0

  public init(studentId: UUID, repo: any OnboardingRepository) {
    self.studentId = studentId
    self.repo = repo.scoped(to: studentId)
  }

  public func loadIfNeeded() async {
    guard state == .idle else { return }
    await reload()
  }

  public func reload() async {
    loadRevision += 1
    let revision = loadRevision
    let previousState = state
    let previouslyFailed = isFailed
    if state == .idle { state = .loading }
    isFailed = false
    do {
      let profile = try await repo.fetchProfile(studentId: studentId)
      guard revision == loadRevision else { return }
      if let profile {
        state = .loaded(profile)
      } else {
        state = .empty
      }
    } catch {
      guard revision == loadRevision else { return }
      if error.isTaskCancellation {
        state = previousState
        isFailed = previouslyFailed
        return
      }
      isFailed = true
      if case .loaded = state { return }  // keep showing the last snapshot
      state = .failed
    }
  }

  /// Card-edit save: PUT the card's patch, then re-fetch so the summaries
  /// reflect the server's truth (spec 032 D10). Returns false to keep the
  /// edit page up.
  public func save(_ patch: OnboardingPatch) async -> Bool {
    await saveChanges(archivePatch: patch, todaysWeight: nil)
  }

  func saveCard(
    _ patch: OnboardingPatch, kind: ProfileCardKind, originalWeight: Decimal?
  ) async -> Bool {
    guard kind == .weight || kind == .basics else { return await save(patch) }
    var archivePatch = patch
    archivePatch.weightKg = .absent
    let weight: Decimal?
    if case .value(let value) = patch.weightKg,
      kind == .weight || value != originalWeight
    {
      weight = value
    } else {
      weight = nil
    }
    return await saveChanges(
      archivePatch: kind == .weight ? nil : archivePatch, todaysWeight: weight)
  }

  private func saveChanges(archivePatch: OnboardingPatch?, todaysWeight: Decimal?) async -> Bool {
    await performSave(.profile) {
      if let archivePatch { _ = try await repo.upsert(archivePatch) }
      if let todaysWeight {
        guard let weights = repo as? any BodyWeightRepository else {
          throw BodyWeightError.unavailable
        }
        _ = try await weights.saveTodaysWeight(todaysWeight)
        BodyWeightChanges.post(studentID: studentId)
      }
    }
  }

  private enum SaveTarget {
    case profile, injuryDraft, injuryConsent
  }

  private func performSave(
    _ target: SaveTarget, write: () async throws -> Void
  ) async -> Bool {
    guard !isSaving else { return false }
    isSaving = true
    defer { isSaving = false }
    saveError = nil
    injuryError = nil
    do {
      try Task.checkCancellation()
      try await write()
      if target != .profile { injuryDraftUnsaved = false }
      await reload()
      return !Task.isCancelled
    } catch {
      guard !error.isTaskCancellation, !Task.isCancelled else { return false }
      switch target {
      case .profile:
        let locked = (error as? OnboardingError) == .oneRMLocked
        saveError = StudentStrings.localized(
          locked ? .myProfileViewModel001 : .myProfileViewModel002)
      case .injuryDraft:
        // GET can confirm authorization without confirming any of the draft's contents.
        injuryDraftUnsaved = true
        injuryError = StudentStrings.localized(.injuryUnsaved)
        await reload()
      case .injuryConsent:
        injuryError = StudentStrings.localized(.myProfileViewModel002)
      }
      return false
    }
  }
}

extension MyProfileViewModel {
  private var injuryPromptKey: String { "injuryConsent.shown.\(studentId.uuidString)" }

  func shouldPromptForInjuries(defaults: UserDefaults = .standard) -> Bool {
    guard let profile = state.profile, profile.userId == studentId else { return false }
    return InjuryConsentPresentation(status: profile.injuryConsent.status)
      .shouldPrompt(alreadyShown: defaults.bool(forKey: injuryPromptKey))
  }

  func markInjuryPromptShown(defaults: UserDefaults = .standard) {
    defaults.set(true, forKey: injuryPromptKey)
  }

  func saveInjuries(_ draft: OnboardingDraft) async -> Bool {
    guard let profile = state.profile,
      InjuryConsentPresentation(
        status: profile.injuryConsent.status, checked: draft.injuryConsentChecked
      ).canEdit
    else { return false }
    return await performSave(.injuryDraft) {
      if profile.injuryConsent.status == .none {
        try await repo.grantInjuryConsent()
      }
      try Task.checkCancellation()
      let saved = try await repo.upsert(draft.profilePatch(for: .injuries))
      try Task.checkCancellation()
      // Only GET is guaranteed to include the consent record.
      loadRevision += 1
      let consent = profile.injuryConsent
      state = .loaded(
        saved.applyingInjuryConsent(
          consent.status == .granted ? consent : .init(status: .granted)))
    }
  }

  func acceptPendingInjuries() async -> Bool {
    guard state.profile?.injuryConsent.status == .pending else { return false }
    return await performSave(.injuryConsent) {
      try await repo.grantInjuryConsent()
      reflectConsent(.init(status: .granted))
    }
  }

  func removeInjuries(reason: InjuryConsent.Removal) async -> Bool {
    let expected: InjuryConsent.Status = reason == .reject ? .pending : .granted
    guard state.profile?.injuryConsent.status == expected else { return false }
    return await performSave(.injuryConsent) {
      try await repo.deleteInjuryConsent(reason: reason)
      reflectConsent(.init(status: .none))
    }
  }

  private func reflectConsent(_ consent: InjuryConsent) {
    loadRevision += 1
    if let profile = state.profile { state = .loaded(profile.applyingInjuryConsent(consent)) }
  }

  func endInjuryEditing() {
    injuryDraftUnsaved = false
    injuryError = nil
  }
}

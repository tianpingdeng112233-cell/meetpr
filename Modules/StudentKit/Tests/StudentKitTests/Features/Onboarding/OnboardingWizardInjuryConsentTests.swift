import CoreModels
import Foundation
import RepositoryContracts
import Testing

@testable import StudentKit

@MainActor
@Test func injuryConsentIsOnlySentOnCheckedCompletion() async throws {
  let harness = WizardHarness()
  let model = harness.viewModel
  await model.load()
  model.draft = OnboardingFixtures.completeDraft()
  for _ in 1...3 { await model.advance() }
  await model.setInjuryConsentChecked(true)
  model.draft.injuryNotes = "Left"
  model.draft.injuryAreas = [.shoulder]
  await model.saveAndExit()
  #expect(harness.repo.upsertedPatches.last?.injuryNotes == .absent)
  let local = await harness.draftStore.load(studentId: OnboardingFixtures.studentId)
  #expect(local?.injuryNotes == "Left")
  #expect(local?.injuryConsentChecked == false)
  #expect(harness.repo.grants == 0)
  harness.repo.grantError = URLError(.notConnectedToInternet)
  await model.complete()
  #expect(harness.repo.completeCallCount == 0)
  #expect(harness.repo.upsertedPatches.last?.injuryAreas == .absent)
  #expect(model.saveBanner != nil)
  harness.repo.grantError = nil
  await model.complete()
  #expect(harness.repo.grants == 1)
  #expect(harness.repo.upsertedPatches.last?.injuryNotes == .value("Left"))
  #expect(harness.repo.upsertedPatches.last?.injuryAreas == .value([.shoulder]))
}

@MainActor
@Test func injuryConsentUncheckedClearsBothFieldsAndAllowsCompletion() async {
  let harness = WizardHarness()
  let model = harness.viewModel
  model.draft = OnboardingFixtures.completeDraft()
  await model.setInjuryConsentChecked(true)
  model.draft.injuryNotes = "Left"
  model.draft.injuryAreas = [.shoulder]
  await model.setInjuryConsentChecked(false)
  #expect(model.draft.injuryNotes.isEmpty)
  #expect(model.draft.injuryAreas.isEmpty)
  await model.complete()
  #expect(harness.repo.grants == 0)
  #expect(harness.repo.completeCallCount == 1)
  #expect(harness.repo.removals.isEmpty)
  #expect(harness.repo.upsertedPatches.last?.injuryNotes == .absent)
}

@MainActor
@Test(arguments: [InjuryConsent.Status.granted, .pending])
func injuryConsentUncheckedCompletionPreservesHistory(status: InjuryConsent.Status) async {
  let harness = WizardHarness()
  harness.repo.fetchResult = OnboardingProfile(
    userId: OnboardingFixtures.studentId, injuryNotes: "Left", injuryAreas: [.shoulder],
    injuryConsent: .init(status: status), createdAt: .now, updatedAt: .now)
  let model = harness.viewModel
  await model.load()
  #expect(model.draft.injuryNotes == "Left")
  await model.setInjuryConsentChecked(true)
  harness.repo.grantError = URLError(.notConnectedToInternet)
  await model.complete()
  await model.setInjuryConsentChecked(false)
  await model.complete()
  #expect(harness.repo.completeCallCount == 1)
  #expect(harness.repo.removals.isEmpty)
  #expect(harness.repo.upsertedPatches.last?.injuryAreas == .absent)
  #expect(harness.repo.upsertedPatches.last?.injuryNotes == .absent)
}

@MainActor
@Test(arguments: [InjuryConsent.Status.granted, .pending])
func injuryConsentSuccessfulGrantPreservesHistoryAfterProfileFailure(
  status: InjuryConsent.Status
) async throws {
  let harness = WizardHarness()
  let repo = harness.repo
  let student = OnboardingFixtures.studentId
  repo.fetchResult = OnboardingProfile(
    userId: student, injuryNotes: "Left", injuryAreas: [.shoulder],
    injuryConsent: .init(status: status), createdAt: .now, updatedAt: .now)
  let model = harness.viewModel
  await model.load()
  await model.setInjuryConsentChecked(true)
  model.draft.injuryNotes = "Edited"
  repo.upsertErrors = [URLError(.timedOut)]
  await model.complete()
  #expect(repo.grants == 1)
  #expect(repo.completeCallCount == 0)
  await model.setInjuryConsentChecked(false)
  #expect(model.draft.injuryNotes.isEmpty)
  #expect(model.draft.injuryAreas.isEmpty)
  await model.complete()
  #expect(repo.removals.isEmpty)
  #expect(repo.completeCallCount == 1)
  #expect(repo.upsertedPatches.last?.injuryAreas == .absent)
  #expect(repo.upsertedPatches.last?.injuryNotes == .absent)
  let saved = try await repo.fetchProfile(studentId: student)
  #expect(saved?.injuryNotes == "Left")
  #expect(saved?.injuryAreas == [.shoulder])
}

@MainActor
@Test func injuryConsentLegacyResponseWithoutDecisionNeverWithdraws() async {
  let harness = WizardHarness()
  harness.repo.fetchResult = OnboardingFixtures.serverProfile()
  let model = harness.viewModel
  await model.load()
  await model.setInjuryConsentChecked(true)
  harness.repo.upsertErrors = [URLError(.timedOut)]
  await model.complete()
  #expect(harness.repo.grants == 1)
  await model.setInjuryConsentChecked(false)
  await model.complete()
  #expect(harness.repo.removals.isEmpty)
}

@MainActor
@Test func injuryConsentFirstWizardWithoutProfileCanWithdrawOwnGrant() async {
  // 404 on entry: a brand-new student has no profile row, an explicit "none".
  let harness = WizardHarness()
  let repo = harness.repo
  let model = harness.viewModel
  await model.load()
  model.draft = OnboardingFixtures.completeDraft()
  for _ in 1...3 { await model.advance() }
  await model.setInjuryConsentChecked(true)
  model.draft.injuryNotes = "Left"
  model.draft.injuryAreas = [.shoulder]
  repo.completeResults = [.failure(URLError(.timedOut))]
  await model.complete()
  #expect(repo.grants == 1)
  await model.setInjuryConsentChecked(false)
  #expect(repo.removals == [.withdraw])
  #expect(!model.draft.injuryConsentChecked)
  #expect(model.draft.injuryNotes.isEmpty)
  await model.complete()
  #expect(repo.removals == [.withdraw])
  #expect(repo.grants == 1)
  #expect(repo.upsertedPatches.last?.injuryNotes == .absent)
}

@MainActor
@Test func injuryConsentUnknownStateAfterLostWithdrawalNeverRegrants() async {
  let harness = WizardHarness()
  let repo = harness.repo
  let model = harness.viewModel
  repo.fetchResult = OnboardingFixtures.serverProfile().applyingInjuryConsent(.init(status: .none))
  await model.load()
  await model.setInjuryConsentChecked(true)
  model.draft.injuryNotes = "Left"
  model.draft.injuryAreas = [.shoulder]
  repo.completeResults = [.failure(URLError(.timedOut))]
  await model.complete()
  #expect(repo.grants == 1)
  // The DELETE commits server-side but its response is lost.
  repo.deleteError = URLError(.timedOut)
  await model.setInjuryConsentChecked(false)
  #expect(model.draft.injuryConsentChecked)

  // Offline restart: the GET fails, so consent state is unknown.
  repo.deleteError = nil
  repo.fetchError = URLError(.notConnectedToInternet)
  let resumed = WizardHarness(repo: repo, draftStore: harness.draftStore).viewModel
  await resumed.load()
  #expect(!resumed.draft.injuryConsentChecked)
  repo.fetchError = nil
  await resumed.complete()
  #expect(repo.grants == 1)
  #expect(repo.removals == [.withdraw, .withdraw])
  #expect(repo.upsertedPatches.last?.injuryNotes == .absent)
  #expect(repo.upsertedPatches.last?.injuryAreas == .absent)
}

@MainActor
@Test func injuryConsentLegacyResponseAfterOwnGrantDropsMarkerWithoutDelete() async {
  let harness = WizardHarness()
  let repo = harness.repo
  let model = harness.viewModel
  repo.fetchResult = OnboardingFixtures.serverProfile().applyingInjuryConsent(.init(status: .none))
  await model.load()
  await model.setInjuryConsentChecked(true)
  model.draft.injuryNotes = "Left"
  repo.completeResults = [.failure(URLError(.timedOut))]
  await model.complete()
  #expect(repo.grants == 1)

  // Restart against a backend that answers without a consent decision.
  repo.fetchResult = OnboardingFixtures.serverProfile()
  let resumed = WizardHarness(repo: repo, draftStore: harness.draftStore).viewModel
  await resumed.load()
  #expect(!resumed.draft.injuryConsentChecked)
  let saved = await harness.draftStore.load(studentId: OnboardingFixtures.studentId)
  #expect(saved?.grantedInThisWizard != true)
  await resumed.complete()
  #expect(repo.removals.isEmpty)
  #expect(repo.grants == 1)
}

@MainActor
@Test(arguments: [false, true])
func injuryConsentResumesOwnGrantAfterRestart(newerServer: Bool) async {
  let harness = WizardHarness()
  let repo = harness.repo
  let student = OnboardingFixtures.studentId
  let profile = OnboardingFixtures.serverProfile()
  repo.fetchResult = profile.applyingInjuryConsent(.init(status: .none))
  let model = harness.viewModel
  await model.load()
  model.draft = OnboardingFixtures.completeDraft()
  await model.setInjuryConsentChecked(true)
  model.draft.injuryNotes = "Left"
  model.draft.injuryAreas = [.shoulder]
  repo.completeResults = [.failure(URLError(.timedOut))]
  await model.complete()
  #expect(repo.completeCallCount == 1)
  #expect(repo.removals.isEmpty)
  #expect(await harness.draftStore.load(studentId: UUID()) == nil)

  repo.fetchResult = OnboardingProfile(
    userId: student, injuryNotes: "Left", injuryAreas: [.shoulder],
    injuryConsent: .init(status: .granted), createdAt: profile.createdAt,
    updatedAt: profile.updatedAt.addingTimeInterval(newerServer ? 7_400 : 7_200))
  let resumed = WizardHarness(repo: repo, draftStore: harness.draftStore).viewModel
  await resumed.load()
  #expect(resumed.draft.injuryConsentChecked)
  await resumed.setInjuryConsentChecked(false)
  #expect(repo.removals == [.withdraw])
  #expect(resumed.draft.injuryNotes.isEmpty)
  #expect(resumed.draft.injuryAreas.isEmpty)
  let cleared = await harness.draftStore.load(studentId: student)
  #expect(cleared?.grantedInThisWizard != true)
  #expect(cleared?.injuryAreas.isEmpty == true)
  await resumed.saveAndExit()
  let reopened = WizardHarness(repo: repo, draftStore: harness.draftStore).viewModel
  await reopened.load()
  #expect(!reopened.draft.injuryConsentChecked)
  await reopened.complete()
  #expect(repo.removals == [.withdraw])
  #expect(repo.upsertedPatches.last?.injuryAreas == .absent)
}

@MainActor
@Test func injuryConsentDoesNotStartNewGrantWithUnwritableDraft() async {
  let store = LocalOnboardingDraftStore(directory: URL(filePath: "/dev/null"))
  let harness = WizardHarness(draftStore: store)
  harness.repo.fetchResult = OnboardingFixtures.serverProfile()
    .applyingInjuryConsent(.init(status: .none))
  let model = harness.viewModel
  await model.load()
  await model.setInjuryConsentChecked(true)
  await model.complete()
  #expect(harness.repo.grants == 0)
  #expect(harness.repo.upsertedPatches.isEmpty)
  #expect(model.saveBanner != nil)
}

@MainActor
@Test func injuryConsentRestartAfterLostWithdrawalResponseDoesNotGrantAgain() async {
  let harness = WizardHarness()
  let repo = harness.repo
  let model = harness.viewModel
  repo.fetchResult = OnboardingFixtures.serverProfile().applyingInjuryConsent(.init(status: .none))
  await model.load()
  await model.setInjuryConsentChecked(true)
  model.draft.injuryNotes = "Left"
  model.draft.injuryAreas = [.shoulder]
  repo.completeResults = [.failure(URLError(.timedOut))]
  await model.complete()
  repo.deleteError = URLError(.timedOut)
  await model.setInjuryConsentChecked(false)
  #expect(model.draft.injuryConsentChecked)

  // The DELETE committed even though the response was lost. GET now explicitly says none.
  let resumed = WizardHarness(repo: repo, draftStore: harness.draftStore).viewModel
  await resumed.load()
  #expect(!resumed.draft.injuryConsentChecked)
  #expect(resumed.draft.injuryAreas.isEmpty)
  #expect(resumed.draft.injuryNotes.isEmpty)
  await resumed.complete()
  #expect(repo.grants == 1)
  #expect(repo.upsertedPatches.last?.injuryNotes == .absent)
}

@MainActor
@Test func injuryConsentUncheckWithdrawsImmediatelyAfterProfileWriteFailure() async {
  let harness = WizardHarness()
  let model = harness.viewModel
  harness.repo.fetchResult = OnboardingFixtures.serverProfile()
    .applyingInjuryConsent(.init(status: .none))
  await model.load()
  model.draft = OnboardingFixtures.completeDraft()
  await model.setInjuryConsentChecked(true)
  harness.repo.upsertErrors = [URLError(.timedOut)]
  await model.complete()
  #expect(harness.repo.grants == 1)
  #expect(harness.repo.completeCallCount == 0)
  await model.setInjuryConsentChecked(false)
  #expect(harness.repo.removals == [.withdraw])
  #expect(!model.draft.injuryConsentChecked)
  await model.complete()
  #expect(harness.repo.removals == [.withdraw])
  #expect(harness.repo.completeCallCount == 1)
}

@MainActor
@Test func injuryConsentWithdrawalFailureKeepsCheckAndAllowsRetry() async {
  let harness = WizardHarness()
  let model = harness.viewModel
  harness.repo.fetchResult = OnboardingFixtures.serverProfile()
    .applyingInjuryConsent(.init(status: .none))
  await model.load()
  let offline = URLError(.notConnectedToInternet)
  harness.repo.completeResults = [.failure(offline), .failure(offline)]
  model.draft = OnboardingFixtures.completeDraft()
  await model.setInjuryConsentChecked(true)
  model.draft.injuryAreas = [.shoulder]
  await model.complete()
  #expect(harness.repo.upsertedPatches.last?.injuryAreas == .value([.shoulder]))
  harness.repo.deleteError = offline
  await model.setInjuryConsentChecked(false)
  #expect(model.draft.injuryConsentChecked)
  #expect(model.draft.injuryAreas == [.shoulder])
  #expect(model.saveBanner == StudentStrings.localized(.myProfileViewModel002))
  #expect(harness.repo.completeCallCount == 1)
  #expect(harness.repo.removals == [.withdraw])
  harness.repo.deleteError = nil
  await model.setInjuryConsentChecked(false)
  #expect(!model.draft.injuryConsentChecked)
  #expect(model.saveBanner == nil)
  #expect(harness.repo.removals == [.withdraw, .withdraw])
  await model.complete()
  await model.complete()
  #expect(harness.repo.completeCallCount == 3)
  #expect(harness.repo.removals == [.withdraw, .withdraw])
  #expect(harness.repo.upsertedPatches.last?.injuryAreas == .absent)
}

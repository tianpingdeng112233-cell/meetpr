import CoreModels
import Foundation
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor
@Test func injuryConsentSaveErrorsStayInTheirOwnEditor() async throws {
  let repo = ScriptedOnboardingRepository()
  let profile = OnboardingFixtures.serverProfile()
  repo.fetchResult = profile
  let model = MyProfileViewModel(studentId: profile.userId, repo: repo)
  await model.loadIfNeeded()
  var draft = OnboardingDraft.from(profile)
  draft.injuryConsentChecked = true
  let offline = URLError(.notConnectedToInternet)
  repo.upsertErrors = [offline, offline]
  #expect(await !model.save(draft.profilePatch(for: .note)))
  let profileError = try #require(model.saveError)
  let record = try InjuryRecordView(model: model, draft: .constant(draft)).inspect()
  let texts = record.findAll(ViewType.Text.self).compactMap { try? $0.string() }
  #expect(!texts.contains(profileError))

  #expect(await !model.saveInjuries(draft))
  #expect(model.saveError == nil)
  #expect(!model.isSaving)
  #expect(await model.save(draft.profilePatch(for: .note)))
  #expect(model.saveError == nil)
}

@MainActor
@Test func injuryConsentFailedFirstSaveKeepsDraftSeparateFromServerGrant() async throws {
  let repo = ScriptedOnboardingRepository()
  let profile = OnboardingFixtures.serverProfile()
  repo.fetchResult = profile
  let model = MyProfileViewModel(studentId: profile.userId, repo: repo)
  await model.loadIfNeeded()
  var draft = OnboardingDraft.from(profile)
  draft.injuryConsentChecked = true
  draft.injuryAreas = [.shoulder]
  draft.injuryNotes = "Left"
  let grant = InjuryConsent(status: .granted, grantedAt: profile.updatedAt)
  repo.fetchResult = profile.applyingInjuryConsent(grant)
  repo.upsertErrors = [URLError(.timedOut)]

  #expect(await !model.saveInjuries(draft))
  #expect(model.state.profile?.injuryConsent == grant)
  #expect(model.state.profile?.injuryAreas.isEmpty == true)
  let view = try InjuryRecordView(model: model, draft: .constant(draft)).inspect()
  let texts = view.findAll(ViewType.Text.self).compactMap { try? $0.string() }
  #expect(!texts.contains(StudentStrings.localized(.injuryVisibility)))
  #expect(!texts.contains(StudentStrings.localized(.injuryGranted)))
  let message = studentCopy(
    "伤病信息尚未保存，请重试", traditional: "傷病資訊尚未儲存，請重試",
    english: "Your injury information hasn’t been saved. Please try again.")
  #expect(texts.contains(message))
  let retained = try view.find(InjuryFieldsSection.self).actualView().draft
  #expect(retained.injuryNotes == "Left")
  #expect(retained.injuryAreas == [.shoulder])

  repo.fetchResult = OnboardingProfile(
    userId: profile.userId, injuryNotes: "Left", injuryAreas: [.shoulder], injuryConsent: grant,
    createdAt: profile.createdAt, updatedAt: profile.updatedAt)
  #expect(await model.saveInjuries(retained))
  #expect(repo.grants == 1)
  #expect(repo.upsertedPatches.last?.injuryNotes == .value("Left"))
  let saved = try InjuryRecordView(model: model, draft: .constant(retained)).inspect()
  _ = try saved.find(text: StudentStrings.localized(.injuryVisibility))
}

@Test func injuryConsentControlsEditingMenuAndOneTimePrompt() {
  let blank = studentCopy("未填写", traditional: "未填寫", english: "Not provided")
  let one = studentCopy("1部伤病", traditional: "1部傷病", english: "1 injury")
  let pending = studentCopy("待授权", traditional: "待授權", english: "Consent needed")
  func check(
    _ status: InjuryConsent.Status, checked: Bool, editable: Bool, row: String, prompt: Bool
  ) {
    let profile = OnboardingProfile(
      userId: UUID(), injuryAreas: [.shoulder], injuryConsent: .init(status: status),
      createdAt: Date(), updatedAt: Date())
    let presentation = InjuryConsentPresentation(status: status, checked: checked)
    #expect(presentation.canEdit == editable)
    #expect(presentation.shouldPrompt(alreadyShown: false) == prompt)
    #expect(!presentation.shouldPrompt(alreadyShown: true))
    let menu = ProfileMenuValues.make(profile: profile, locale: studentTestLocale)
    #expect(menu.health == row)
    #expect(menu.isInjuryPending == prompt)
  }
  check(.none, checked: false, editable: false, row: blank, prompt: false)
  check(.none, checked: true, editable: true, row: blank, prompt: false)
  check(.granted, checked: false, editable: true, row: one, prompt: false)
  check(.pending, checked: false, editable: false, row: pending, prompt: true)
  check(.pending, checked: true, editable: false, row: pending, prompt: true)
}

@MainActor
@Test func injuryConsentRejectionAndWithdrawalClearOnlyInjuries() async throws {
  let pending = OnboardingProfile(
    userId: UUID(), injuryNotes: "Left", injuryAreas: [.shoulder],
    injuryConsent: .init(status: .pending), noteToCoach: "Keep",
    createdAt: Date(), updatedAt: Date())
  let repo = InMemoryOnboardingRepository(studentId: pending.userId, seed: pending)
  let model = MyProfileViewModel(studentId: pending.userId, repo: repo)
  await model.loadIfNeeded()
  #expect(await model.removeInjuries(reason: .reject))
  let cleared = try #require(model.state.profile)
  #expect(cleared.injuryConsent.status == .none)
  #expect(cleared.injuryAreas.isEmpty)
  #expect(cleared.injuryNotes == nil)
  var draft = OnboardingDraft()
  #expect(await !model.saveInjuries(draft))
  draft.injuryConsentChecked = true
  draft.injuryAreas = [.wrist]
  #expect(await model.saveInjuries(draft))
  #expect(model.state.profile?.injuryConsent.status == .granted)
  #expect(model.state.profile?.injuryAreas == [.wrist])
  #expect(await model.removeInjuries(reason: .withdraw))
  let saved = try #require(model.state.profile)
  #expect(saved.injuryAreas.isEmpty)
  #expect(saved.injuryNotes == nil)
  #expect(saved.noteToCoach == "Keep")
}

@MainActor
@Test func injuryConsentPromptIsScopedToStudentAndDismissalDoesNotReject() async throws {
  let suite = UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  func pendingStudent() async -> MyProfileViewModel {
    let profile = OnboardingProfile(
      userId: UUID(), injuryNotes: "Left", injuryConsent: .init(status: .pending),
      createdAt: Date(), updatedAt: Date())
    let repo = InMemoryOnboardingRepository(studentId: profile.userId, seed: profile)
    let model = MyProfileViewModel(studentId: profile.userId, repo: repo)
    await model.loadIfNeeded()
    return model
  }
  let first = await pendingStudent()
  #expect(first.shouldPromptForInjuries(defaults: defaults))
  first.markInjuryPromptShown(defaults: defaults)
  await first.reload()
  #expect(!first.shouldPromptForInjuries(defaults: defaults))
  #expect(first.state.profile?.injuryConsent.status == .pending)
  let second = await pendingStudent()
  #expect(second.shouldPromptForInjuries(defaults: defaults))
  #expect(await second.acceptPendingInjuries())
  #expect(second.state.profile?.injuryConsent.status == .granted)
  #expect(second.state.profile?.injuryNotes == "Left")
  let accepted = try #require(second.state.profile)
  let menu = ProfileMenuValues.make(profile: accepted, locale: studentTestLocale)
  #expect(menu.health == studentCopy("已填写", traditional: "已填寫", english: "Added"))
  #expect(!second.shouldPromptForInjuries(defaults: defaults))
}

@Test func injuryVisibilityPromiseNeedsSavedContent() {
  let student = UUID()
  let empty = OnboardingProfile(
    userId: student, injuryConsent: .init(status: .granted), createdAt: .now, updatedAt: .now)
  let filled = OnboardingProfile(
    userId: student, injuryNotes: "Left", injuryConsent: .init(status: .granted),
    createdAt: .now, updatedAt: .now)
  let granted = InjuryConsentPresentation(status: .granted)
  #expect(!granted.promisesCoachVisibility(profile: empty))
  #expect(granted.promisesCoachVisibility(profile: filled))
  #expect(!InjuryConsentPresentation(status: .none).promisesCoachVisibility(profile: filled))
}

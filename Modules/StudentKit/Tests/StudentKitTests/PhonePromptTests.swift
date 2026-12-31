import Foundation
import RepositoryContracts
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@Test func phonePromptRequiresQuietTrainingAndResolvedHigherPriorities() {
  for flags in 0..<32 {
    let decision = PhonePrompt.allowed(
      eligible: flags & 1 == 0, consumed: flags & 2 != 0,
      reserved: flags & 4 != 0, checkedUpdates: flags & 8 == 0,
      needsPhone: flags & 16 == 0)
    #expect(decision == (flags == 0))
  }
}

@MainActor
@Test func privacyPlanAndBackgroundEachPreventLaterBinding() async {
  for event in ["privacy", "plan", "background", "none"] {
    let launch = UpdateLaunch()
    let notes = UpdateNotesSession(
      studentID: UUID(), repository: nil, defaults: .standard, launch: launch)
    let account = PhoneAccount()
    account.needsPrompt = true
    await account.connectionChanged(true)
    await notes.prepare()
    if event == "privacy" { launch.privacyPresented() }
    if event == "background" { launch.backgrounded() }
    notes.consider(eligible: true, bound: true, planPresented: event == "plan", phone: account)
    notes.consider(eligible: true, bound: true, planPresented: false, phone: account)
    #expect((account.dialog == .bind) == (event == "none"))
    account.dialog = nil
    notes.consider(eligible: true, bound: true, planPresented: false, phone: account)
    #expect(account.dialog == nil)
  }
}

@MainActor
@Test(arguments: [true, false])
func onlyAutomaticRestSettingsDeferBindingUntilNextLaunch(automatic: Bool) async {
  let launch = UpdateLaunch()
  let ring = RestRingSession(controller: NoOpRestTimerActivityController())
  if automatic {
    ring.updatePresentationContext(isTrainable: true, hasOtherPresentation: false)
  } else {
    ring.openSettings()
  }
  ring.firstSettingsDidAppear(launch: launch)
  ring.dismiss()
  #expect(!launch.consumed && !launch.blocksPlan)

  let account = PhoneAccount()
  account.needsPrompt = true
  await account.connectionChanged(true)
  let student = UUID()
  for (index, current) in [launch, UpdateLaunch()].enumerated() {
    let notes = UpdateNotesSession(
      studentID: student, repository: nil, defaults: .standard, launch: current)
    await notes.prepare()
    notes.consider(eligible: true, bound: true, planPresented: false, phone: account)
    #expect((account.dialog == .bind) == (!automatic || index == 1))
    account.dialog = nil
  }
}

@MainActor
@Test(arguments: [true, false])
func disabledPhoneFeatureKeepsPlanPriority(privacy: Bool) async {
  let launch = UpdateLaunch()
  let notes = UpdateNotesSession(
    studentID: UUID(), repository: nil, defaults: .standard, launch: launch, demo: true)
  let phone = PhoneAccount()
  phone.status = .disabled
  notes.phone = phone
  await notes.prepare()
  if privacy { launch.privacyPresented() }
  notes.consider(eligible: true, bound: true, planPresented: false)
  #expect(notes.isPresented == !privacy)
  #expect(!notes.blocksPlan)
}

@MainActor
@Test func failedAccountLookupKeepsChangePasswordAvailable() throws {
  let phone = PhoneAccount()
  phone.status = .unavailable
  phone.hasPassword = false
  let view = AccountSecuritySection(
    studentID: UUID(), account: InMemoryAccountRepository(),
    logs: InMemoryStudentTrainingLogRepository(),
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore()), onLogout: nil
  ).environment(phone)
  let inspected = try view.inspect()
  _ = try inspected.find(viewWithAccessibilityIdentifier: "account.changePassword")
  _ = try inspected.find(text: StudentStrings.localized(.accountSecuritySheets001))
}

@MainActor
@Test func nextLoginStartsWithFreshNoticeBudget() async {
  let old = UpdateLaunch.shared
  old.privacyPresented()
  old.backgrounded()
  let student = UUID()
  old.checks[student] = Task { false }
  PhoneAccount.loginSucceeded()
  let next = UpdateLaunch.shared
  #expect(!next.consumed && !next.blocksPlan && !next.defersPhoneBinding)
  #expect(next.checks[student] == nil)
  PhoneAccount.loginSucceeded()
  let notes = UpdateNotesSession(
    studentID: student, repository: nil, defaults: .standard, launch: next, demo: true)
  await notes.prepare()
  notes.consider(eligible: true, bound: true, planPresented: false)
  #expect(notes.isPresented)
}

@MainActor
@Test func offlineAfterAccountCheckSuppressesBindingAndRecoveryIsQuiet() async {
  let phone = PhoneAccount()
  let notes = UpdateNotesSession(
    studentID: UUID(), repository: nil, defaults: .standard, launch: UpdateLaunch())
  notes.phone = phone
  await notes.prepare()
  phone.status = .ready
  phone.needsPrompt = true
  await phone.connectionChanged(true)
  #expect(notes.phoneReady)
  phone.keyboardVisible = true
  #expect(!notes.phoneReady)
  phone.keyboardVisible = false
  #expect(notes.phoneReady)
  await phone.connectionChanged(false)
  #expect(!notes.phoneReady)
  notes.considerPhone(eligible: true, account: phone)
  #expect(phone.dialog == nil)
  await phone.connectionChanged(true)
  #expect(!notes.phoneReady)
}

@MainActor
@Test func offlineLookupRetriesOncePerReconnectOrForeground() async {
  let phone = PhoneAccount()
  phone.status = .unavailable
  var retries = 0
  phone.retry = { retries += 1 }
  await phone.connectionChanged(false)
  await phone.connectionChanged(true)
  await phone.connectionChanged(true)
  #expect(retries == 1)
  await phone.retryIfNeeded()
  #expect(retries == 2)
  phone.status = .ready
  await phone.retryIfNeeded()
  #expect(retries == 2)
  phone.status = .checking
  await phone.connectionChanged(false)
  await phone.connectionChanged(true)
  await phone.finishLookup(.unavailable)
  #expect(retries == 3)
}

@MainActor
@Test func newAccountSkipsUpdateNotesButStillGetsBindingPrompt() async {
  let student = UUID()
  let launch = UpdateLaunch()
  launch.newAccounts.insert(student)
  let notes = UpdateNotesSession(
    studentID: student, repository: nil, defaults: .standard, launch: launch, demo: true)
  let account = PhoneAccount()
  account.needsPrompt = true
  await account.connectionChanged(true)
  await notes.prepare()
  notes.consider(
    eligible: true, bound: true, planPresented: false, daySkipEnabled: true, phone: account)
  #expect(!notes.isPresented)
  #expect(account.dialog == .bind)
}

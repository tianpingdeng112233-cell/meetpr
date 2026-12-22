import CoreModels
import DesignSystem
import Foundation
import Networking
import RepositoryContracts
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor
@Test func profileAboutRowsKeepOrderValuesAndExistingEditors() async throws {
  let profile = StudentDemoSeed.makeOnboardingProfile(studentID: StudentDemoSeed.studentID)
  var opened: [ProfileCardKind] = []
  let view = ProfileDetailRows(
    destination: .about, profile: profile, readiness: nil,
    onEdit: { opened.append($0) }, onReadiness: {})
  let rows = try view.inspect().findAll(MyProfileValueRow.self)
  #expect(
    try rows.map { try $0.actualView().label } == [
      StudentStrings.localized(.profileCardsSection002),
      StudentStrings.localized(.myProfileView011),
      studentCopy("目标与顾虑", traditional: "目標與顧慮", english: "Goals and concerns"),
    ])
  #expect(try rows[0].actualView().value == "178 cm · 83.00 kg")
  try #require(rows.count == 3)
  #expect(try rows[2].actualView().value == OnboardingSummaryFormatter.note(profile))
  let buttons = try view.inspect().findAll(ViewType.Button.self)
  for button in buttons { try button.tap() }
  #expect(opened == [.basics, .background, .note])
  let repository = InMemoryOnboardingRepository(studentId: profile.userId, seed: profile)
  let model = MyProfileViewModel(studentId: profile.userId, repo: repository)
  await model.loadIfNeeded()
  var patch = OnboardingPatch()
  patch.weightKg = .value(84)
  #expect(await model.save(patch))
  let saved = try #require(model.state.profile)
  #expect(ProfileMenuValues.make(profile: saved).about == "178 cm · 84.00 kg")
  let updated = ProfileDetailRows(
    destination: .about, profile: saved, readiness: nil, onEdit: { _ in }, onReadiness: {})
  #expect(
    try updated.inspect().findAll(MyProfileValueRow.self)[0].actualView().value
      == "178 cm · 84.00 kg")
}

@MainActor
@Test func profileInjuryHistoryTitleMatchesMenuAndDetailInAllLanguages() throws {
  for (language, expected) in [
    ("zh-Hans", "伤病记录"), ("en", "Injury history"), ("zh-Hant", "傷病記錄"),
  ] {
    #expect(
      StudentStrings.fixtureName(.profileHealth, locale: Locale(identifier: language)) == expected)
  }
  #expect(
    ProfileMenuDestination.health.title
      == studentCopy("伤病记录", traditional: "傷病記錄", english: "Injury history"))
  let profile = StudentDemoSeed.makeOnboardingProfile(studentID: StudentDemoSeed.studentID)
  let view = ProfileHomeContent(
    identity: ProfileIdentity(loginIdentifier: "person@example.com"), state: .loaded(profile),
    isFailed: false, onOpen: { _ in }, onRetry: {}, onOneRMInfo: {})
  let rows = try view.inspect().findAll(StudentMenuRow.self)
  #expect(
    try rows[1].actualView().title
      == studentCopy("伤病记录", traditional: "傷病記錄", english: "Injury history"))
}

@MainActor
@Test func profileHealthRowsKeepSummariesAndExistingDestinations() throws {
  let profile = StudentDemoSeed.makeOnboardingProfile(studentID: StudentDemoSeed.studentID)
  var readinessOpened = false
  var editor: ProfileCardKind?
  let view = ProfileDetailRows(
    destination: .health, profile: profile, readiness: nil,
    onEdit: { editor = $0 }, onReadiness: { readinessOpened = true })
  let rows = try view.inspect().findAll(MyProfileValueRow.self)
  #expect(
    try rows.map { try $0.actualView().label } == [
      StudentStrings.localized(.myProfileView005)
    ])
  let injurySummary = try rows[0].actualView().value
  expectShoulderInjury(injurySummary)
  let buttons = try view.inspect().findAll(ViewType.Button.self)
  try buttons[0].tap()
  #expect(!readinessOpened)
  #expect(editor == .injuries)
}

@MainActor
@Test func profileSettingsAppearanceBlocksAndSignOutUseExistingActions() async throws {
  var selection = MeetPRAppearance.light
  let options = ProfileAppearanceOptions(
    selection: Binding(get: { selection }, set: { selection = $0 }))
  let blocks = try options.inspect().findAll(StudentSelectionBlock.self)
  #expect(blocks.count == 3)
  #expect(try blocks.map { try $0.actualView().isSelected } == [false, true, false])
  try blocks[2].find(ViewType.Button.self).tap()
  #expect(selection == .dark)
  let signedOut: Bool = try await withCheckedThrowingContinuation { continuation in
    let button = ProfileSignOutButton { continuation.resume(returning: true) }
    do {
      try button.inspect().find(ViewType.Button.self).tap()
    } catch {
      continuation.resume(throwing: error)
    }
  }
  #expect(signedOut)
}

@MainActor
@Test(arguments: [MeetPRBuildTrack.china, .global], [true, false])
func profileSettingsWithdrawalRequiresChinaAndLogout(track: MeetPRBuildTrack, canLogOut: Bool)
  throws
{
  let group = ComplianceSettingsGroup(
    canLogOut: canLogOut, onWithdrawConsent: {}, buildTrack: track)
  let inspected = try group.inspect()
  let rows = inspected.findAll(ViewType.Button.self).compactMap {
    try? $0.accessibilityIdentifier()
  }
  var expected = [
    "compliance.help", "compliance.terms", "compliance.privacy", "compliance.permissions",
    "compliance.about",
  ]
  if track == .china && canLogOut { expected.insert("compliance.withdrawConsent", at: 3) }
  #expect(rows == expected)
  #expect(inspected.findAll(MyProfileDivider.self).count == expected.count - 1)
}

@MainActor
@Test func profileSettingsWithdrawalRequiresExplicitConfirmation() throws {
  var showing = false
  var withdrawals = 0
  let row = PrivacyWithdrawalRow(
    isPresented: Binding(get: { showing }, set: { showing = $0 }),
    onConfirm: { withdrawals += 1 })
  let button = try row.inspect().find(ViewType.Button.self)
  let title = ComplianceStrings.text("withdrawConsent")
  _ = try button.labelView().find(text: title)
  try button.tap()
  #expect(showing)
  #expect(withdrawals == 0)
  let alert = try button.alert()
  #expect(try alert.title().string() == title)
  #expect(try alert.message().text().string() == ComplianceStrings.text("withdrawConsent.message"))
  let cancel = try alert.actions().find(button: StudentStrings.localized(.addedCancel))
  #expect(try cancel.role() == .cancel)
  try cancel.tap()
  #expect(withdrawals == 0)
  try alert.dismiss()
  try button.tap()
  let confirm = try button.alert().actions().find(
    button: ComplianceStrings.text("withdrawConsent.confirm"))
  #expect(try confirm.role() == .destructive)
  try confirm.tap()
  #expect(withdrawals == 1)
}

@MainActor
@Test func profileSettingsAndInvitationCopyInAllLanguages() throws {
  let translations = [
    (
      "zh-Hans", "绑定教练", "去绑定", "撤回隐私政策同意", "确认撤回",
      "撤回后将退出登录，再次使用 MeetPR 需重新同意隐私政策。撤回不会删除账号和数据。如需删除账号，请前往账号设置。"
    ),
    (
      "zh-Hant", "繫結教練", "去繫結", "撤回隱私政策同意", "確認撤回",
      "撤回後將登出，再次使用 MeetPR 需重新同意隱私政策。撤回不會刪除帳號和資料。如需刪除帳號，請前往帳號設定。"
    ),
    (
      "en", "Connect with a coach", "Connect", "Withdraw privacy consent", "Withdraw consent",
      "You’ll be signed out and will need to agree to the Privacy Policy again to use MeetPR. "
        + "Your account and data will be kept. To delete your account, go to account settings."
    ),
  ]
  for (language, card, profile, title, confirm, message) in translations {
    let bundle = try studentLanguageBundle(language)
    func text(_ key: String) -> String {
      bundle.localizedString(forKey: "student.\(key)", value: nil, table: nil)
    }
    #expect(text("shellConnectCoach") == card)
    #expect(text("shellProfileConnect") == profile)
    #expect(text("compliance.withdrawConsent") == title)
    #expect(text("compliance.withdrawConsent.confirm") == confirm)
    #expect(text("compliance.withdrawConsent.message") == message)
  }
}

@MainActor
@Test func profileSettingsContainsPreferencesAndAllAccountRowsInOrder() throws {
  let studentID = UUID()
  let suite = "ProfileSettingsTests.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let plans = InMemoryStudentPlanRepository(
    store: StudentRootDemoPlanStore(studentID: studentID, plan: StudentDemoSeed.makePlanView()))
  let inspected = try MyProfileFallbackRows(
    studentID: studentID, plans: plans, account: InMemoryAccountRepository(),
    logs: InMemoryStudentTrainingLogRepository(),
    restTimerSettings: UserDefaultsRestTimerSettingsStore(defaults: defaults),
    trainingReminderServices: TrainingReminderServices(
      store: TrainingReminderUserDefaultsStore(defaults: defaults),
      center: FakeTrainingReminderNotificationCenter()), onLogout: {}
  ).inspect()
  let rows = try inspected.findAll(MyProfileValueRow.self)
  #expect(
    try rows.map { try $0.actualView().label } == [
      StudentStrings.localized(.trainingReminderPreferenceRow001)
    ])
  #expect(
    try rows.map { try $0.actualView().value } == [
      TrainingReminderCopy.summary(for: .defaultValue)
    ])
  let complianceRows = inspected.findAll(ViewType.Button.self).compactMap {
    try? $0.accessibilityIdentifier()
  }
  .filter { $0.hasPrefix("compliance.") }
  #expect(
    complianceRows == [
      "compliance.help", "compliance.terms", "compliance.privacy", "compliance.permissions",
      "compliance.about",
    ])
  let account = try inspected.find(AccountSecuritySection.self)
  let buttons = try account.findAll(ViewType.Button.self)
  #expect(
    try buttons.map { try $0.accessibilityIdentifier() } == [
      "account.changePassword", "account.export", "account.delete",
    ])
  #expect(try inspected.findAll(AppearancePreferenceRow.self).count == 1)
  #expect(try inspected.findAll(ProfileSignOutButton.self).count == 1)
}

@MainActor
@Test func spec095ArchiveCardsHideRetiredEditorsForExistingProfiles() throws {
  let profile = StudentDemoSeed.makeOnboardingProfile(studentID: StudentDemoSeed.studentID)
  let repo = InMemoryOnboardingRepository(studentId: profile.userId, seed: profile)
  let model = MyProfileViewModel(studentId: profile.userId, repo: repo)
  let view = ProfileCardsSection(profile: profile, viewModel: model)
  let links = try view.inspect().findAll(ViewType.NavigationLink.self)
  #expect(links.count == 4)
  for key: StudentStrings.Key in [
    .meetTitle, .profileCardsSection004, .profileCardsSection005, .profileCardsSection006,
  ] {
    #expect(throws: (any Error).self) {
      try view.inspect().find(text: StudentStrings.localized(key))
    }
  }
}

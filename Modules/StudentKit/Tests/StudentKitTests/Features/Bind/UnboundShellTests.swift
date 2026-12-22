import CoreModels
import DesignSystem
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor
@Test func unboundInvitationUsesSeparateCardAndProfileActions() throws {
  let invitation = StudentBindingInvitation(pending: nil, open: {})
  #expect(invitation.profileTitle == studentCopy("去绑定", traditional: "去繫結", english: "Connect"))
  let waiting = StudentBindingInvitation(
    pending: BindFixtures.request(status: .pending), open: {})
  #expect(
    waiting.profileTitle
      == studentCopy(
        "David · 等待确认", traditional: "David · 等待確認", english: "David · Pending confirmation"))
  for prompt: StudentStrings.Key in [
    .shellTrainingInvite, .shellCoachInvite, .shellCurveInvite, .shellHistoryInvite,
    .shellIntensityInvite,
  ] {
    let card = BindingInvitationCard(invitation: invitation, prompt: prompt)
    let button = try card.inspect().find(GoldCTA.self)
    let expected = studentCopy("绑定教练", traditional: "繫結教練", english: "Connect with a coach")
    #expect(try button.find(ViewType.Text.self).string() == expected)
  }
}

@MainActor
@Test(arguments: [false, true])
func selectedCompletedWeekDayUsesExampleAppearance(isExample: Bool) throws {
  let day = try #require(StudentDemoSeed.previewPlan().days.first)
  let selected = TrainingSequenceDay(day: day, dayNumber: 1, state: .completed, isSelected: true)
  var row = TrainingWeekCalendarRow(
    cells: [.training(selected)], today: day.date, onSelect: { _ in }, onSwipe: { _ in })
  if isExample { row.isExample = true }

  let label = try row.inspect().find(ViewType.Button.self).labelView()
  let date = try label.find(text: String(Calendar.current.component(.day, from: day.date)))
  let ring = try date.overlay().shape().fillShapeStyle(Color.self)
  #expect(ring == (isExample ? Color.MeetPR.textMuted : Color.MeetPR.gold500))
  let checks = label.findAll(ViewType.Image.self) { try $0.actualImage().name() == "checkmark" }
  #expect(checks.count == (isExample ? 0 : 1))
}

@MainActor
@Test(arguments: [BindRequestStatus.pending, .rejected, .expired, .cancelled, .accepted, nil])
func gateRendersExpectedShellCard(status: BindRequestStatus?) async throws {
  let request = status.map { BindFixtures.request(status: $0) }
  let harness = makeGate(mine: .success(request))
  await harness.gate.load()
  let gate = BindGateView(
    studentId: BindFixtures.studentId, bind: harness.repo, stash: harness.stash,
    isOnboardingComplete: { true }, onboardingFlow: { _, _ in EmptyView() },
    evaluationFlow: { _, _ in EmptyView() },
    shell: { invitation in Text(invitation.pending == nil ? "invite" : "waiting") },
    content: { _, _ in Text("bound") })
  let expected = status == .accepted ? "bound" : (status == .pending ? "waiting" : "invite")
  _ = try gate.gateBody(for: harness.gate.state).inspect().find(text: expected)
}

@MainActor
@Test func backgroundWakePreservesUnboundStudentsPendingCompletion() async throws {
  let student = BindFixtures.studentId
  let plan = StudentAddedTestPlan.unsettledDemo()
  let day = try #require(plan.days.first)
  let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
  let storage = MemorySetSyncStorage()
  let gate = try WorkoutCompletionGate(studentID: student, storage: storage)
  try gate.request(dayID: day.id)
  try gate.waitForVideos(dayID: day.id, trainingDate: day.scheduledDate, startedAt: .now)
  let runtime = StudentSetSyncRuntime(
    identity: { student }, hasActiveBinding: { _ in false },
    factory: { id, videos in
      let queue = try SetSyncQueue(studentID: id, storage: storage) { .planned($0.plannedLog) }
      return StudentSetSyncSession(queue: queue, plans: plans, videos: videos, onLogout: {})
    })
  await runtime.recover(videos: VideoUploadHarness().manager)
  #expect(try await plans.fetchDay(studentID: student, dayID: day.id)?.completedAt == nil)
  #expect(try WorkoutCompletionGate(studentID: student, storage: storage).pendingDays == [day.id])
}

@MainActor
@Test func unboundGateHasNoSettingsEntry() throws {
  let accepted = BindFixtures.request(status: .accepted)
  let date = BindFixtures.referenceDate
  let evaluation = EvaluationPeriod(
    id: UUID(), studentId: accepted.studentId, coachId: accepted.coachId,
    bindRequestId: accepted.id, startedAt: date, expectedEndAt: date.addingTimeInterval(86_400),
    completedAt: nil, completionType: nil, inProgress: true, overdue: false)
  let states: [BindGateState] = [
    .needsCode(prefillDisplayName: nil, notice: nil),
    .pendingAcceptance(BindFixtures.request(status: .pending)),
    .needsOnboarding(.init(code: "ABC123", displayName: "Taylor", stashedAt: date)),
    .evaluationActive(accepted, evaluation), .welcome(accepted), .failed,
  ]
  let harness = makeGate(mine: .success(nil))
  let gate = BindGateView(
    studentId: BindFixtures.studentId, bind: harness.repo, stash: harness.stash,
    isOnboardingComplete: { false }, onboardingFlow: { _, _ in Text("onboarding") },
    evaluationFlow: { _, _ in Text("evaluation") }, shell: { _ in Text("shell") },
    content: { _, _ in EmptyView() })

  // The loading body includes modifiers shared by every route, including the former bottom inset.
  try expectNoSettingsEntry(in: gate.body, state: .loading)
  for state in states {
    try expectNoSettingsEntry(in: gate.gateBody(for: state), state: state)
  }
}

@MainActor
private func expectNoSettingsEntry(in view: some View, state: BindGateState) throws {
  let tree = try view.inspect()
  let settings = StudentStrings.localized(.profileSettings)
  let buttons = tree.findAll(ViewType.Button.self) {
    (try? $0.labelView().find(text: settings)) != nil
  }
  let icons = tree.findAll(ViewType.Image.self) { try $0.actualImage().name() == "gearshape" }
  #expect(buttons.isEmpty && icons.isEmpty, "Unexpected settings entry in \(state)")
}

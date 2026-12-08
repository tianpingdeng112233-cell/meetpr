import CoreModels
import DesignSystem
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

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

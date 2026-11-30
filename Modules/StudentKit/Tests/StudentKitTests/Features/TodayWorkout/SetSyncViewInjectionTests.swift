import Foundation
import SwiftUI
import Testing

@testable import StudentKit

@Suite @MainActor struct SetSyncViewInjectionTests {
  @Test func workoutViewPassesQueueAcrossItsHostingBoundary() async throws {
    let student = StudentDemoSeed.studentID
    let plan = StudentAddedTestPlan.unsettledDemo()
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) { _ in
      throw URLError(.notConnectedToInternet)
    }
    let view = TodayWorkoutView(
      studentID: student, setSyncQueue: queue,
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: OfflineSetTestRepository())
    let state = try #require(
      Mirror(reflecting: view).descendant("_viewModel") as? State<TodayWorkoutViewModel>)
    let model = state.wrappedValue
    await model.load(dayID: plan.days[0].id, studentID: student)
    #expect(await model.commitSet(rowIndex: 0))
    #expect(queue.pendingCount == 1)
    #expect(model.currentDrafts?.first?.completed == true)
    #expect(model.actionErrorMessage == nil)
  }
}

@MainActor
@Test func coldStartRefusalSurvivesUntilTheWorkoutOpens() async throws {
  let student = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let storage = MemorySetSyncStorage()
  let queue = try SetSyncQueue(studentID: student, storage: storage) { _ in
    throw SetSyncFailure.videoRemovalRefused(StudentStrings.localized(.addedRated))
  }
  var row = SetSyncQueueTests.draft()
  row.isExtra = true
  row.loggedSetID = UUID()
  let day = plan.days[0].id
  try queue.enqueue(
    dayID: day, trainingDate: .now, draft: row, deleting: true, confirmedVideoID: UUID())
  await queue.drain()
  let restored = try SetSyncQueue(studentID: student, storage: storage) { _ in .deleted }
  #expect(restored.pendingCount == 0)
  #expect(!restored.isRemovingVideo(setID: row.loggedSetID))
  #expect(restored.overlay(dayID: day, drafts: [row]).map(\.id) == [row.id])
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
    logs: InMemoryStudentTrainingLogRepository(), setSyncQueue: restored)
  await model.load(dayID: day, studentID: student)
  #expect(model.actionErrorMessage == StudentStrings.localized(.addedRated))
  model.clearActionError()
  #expect(restored.records.isEmpty)
  #expect(model.actionErrorMessage == nil)
}

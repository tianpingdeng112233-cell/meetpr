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

@MainActor
@Test func refusalRestoresVisibleExtraAndAllowsTheNextEdit() async throws {
  let student = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let day = plan.days[0]
  let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) { record in
    if record.deleting {
      throw SetSyncFailure.videoRemovalRefused(StudentStrings.localized(.addedRated))
    }
    return .planned(record.plannedLog)
  }
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
    logs: InMemoryStudentTrainingLogRepository(), setSyncQueue: queue)
  await model.load(dayID: day.id, studentID: student)
  model.addExtraSet(exerciseID: day.exercises[0].id)
  let index = try #require(model.currentDrafts?.firstIndex { $0.isExtra })
  _ = await model.ensureLoggedSetID(rowIndex: index)
  await queue.drain()
  let extra = try #require(model.currentDrafts?[index])
  #expect(await model.removeStudentRow(id: extra.id))
  await queue.drain()
  #expect(model.actionErrorMessage == StudentStrings.localized(.addedRated))
  let restored = try #require(model.currentDrafts?.firstIndex { $0.id == extra.id })
  #expect(model.currentDrafts?[restored].loggedSetID == extra.loggedSetID)
  model.clearActionError()
  model.updateWeight(rowIndex: restored, weight: 55)
  #expect(await model.commitSet(rowIndex: restored))
  await queue.drain()
  #expect(model.currentDrafts?[restored].actualWeight == 55)
  #expect(queue.pendingCount == 0)
}

@MainActor
@Test func plainRefusalSurvivesOpeningTheWorkoutWithAnEmptyCache() async throws {
  let student = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let day = plan.days[0]
  let storage = MemorySetSyncStorage()
  let queue = try SetSyncQueue(studentID: student, storage: storage) { _ in
    throw SetSyncFailure.videoRemovalRefused(StudentStrings.localized(.addedRated))
  }
  var row = SetSyncQueueTests.draft()
  row.isExtra = true
  row.loggedSetID = UUID()
  try queue.enqueue(dayID: day.id, trainingDate: day.scheduledDate, draft: row, deleting: true)
  await queue.drain()
  let reopened = try SetSyncQueue(studentID: student, storage: storage) { _ in .deleted }
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
    logs: InMemoryStudentTrainingLogRepository(), setSyncQueue: reopened)
  await model.load(dayID: day.id, studentID: student)
  #expect(model.actionErrorMessage == StudentStrings.localized(.addedRated))
  #expect(model.currentDrafts?.contains { $0.loggedSetID == row.loggedSetID } == true)
  #expect(reopened.pendingCount == 0)
  model.clearActionError()
  #expect(model.actionErrorMessage == nil)
}

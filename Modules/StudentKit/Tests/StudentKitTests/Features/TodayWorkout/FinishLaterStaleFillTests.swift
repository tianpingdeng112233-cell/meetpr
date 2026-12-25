import CoreModels
import Foundation
import Testing

@testable import StudentKit

extension PublishedDayTrainingTests {
  @Test func finishLaterOfflineFillKeepsTheAcknowledgedNumbers() async throws {
    let student = StudentDemoSeed.studentID
    let plan = try await cachedFillPlan(student: student)
    let day = plan.days[0]
    let completedAt = try #require(day.completedAt)
    let logs = SettledDayLogs()
    logs.authoritative = false
    let queue = try SetSyncQueue(
      studentID: student, storage: MemorySetSyncStorage(), now: { completedAt },
      send: { .planned($0.plannedLog) })
    var edited = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])[1]
    edited.completed = false
    edited.assumed = false
    edited.filledBy = nil
    edited.actualWeight = 95
    try queue.enqueue(
      dayID: day.id, trainingDate: day.date, draft: edited,
      recordedAt: completedAt.addingTimeInterval(-60))
    await queue.drain()
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: logs, setSyncQueue: queue, now: { completedAt })
    // The numbers must survive more than one offline read.
    for _ in 0..<2 {
      await model.load(dayID: day.id, studentID: student)
      let row = try #require(model.currentDrafts?[1])
      #expect(row.completed && row.filledBy == "hold" && row.actualWeight == 95)
      #expect(!model.canWriteRow(row))
      #expect(model.openSetCount(for: day) == 1)
    }
    // Only a seed keeps the server's fill marker in the in-memory repository.
    logs.base = InMemoryStudentTrainingLogRepository(seed: [
      StudentSetLog(
        id: UUID(), studentID: student, planExerciseID: edited.planExerciseID,
        exerciseID: edited.exerciseID, setIndex: edited.prescribed.setIndex,
        loggedAt: completedAt, weightKg: 95, reps: 5, completed: true, filledBy: "hold",
        assumed: true)
    ])
    logs.authoritative = true
    await model.refreshCurrentPlan(dayID: day.id, studentID: student)
    let confirmed = try #require(model.currentDrafts?[1])
    #expect(confirmed.completed && confirmed.filledBy == "hold" && confirmed.actualWeight == 95)
    #expect(queue.records.isEmpty)
  }

  @Test func finishLaterClearedFillStaysOpenWithAnOldPlan() async throws {
    let student = StudentDemoSeed.studentID
    let plan = try await cachedFillPlan(student: student)
    let day = plan.days[0]
    let completedAt = try #require(day.completedAt)
    let logs = SettledDayLogs()
    logs.authoritative = false
    let queue = try SetSyncQueue(
      studentID: student, storage: MemorySetSyncStorage(), now: { completedAt },
      send: { .planned(try await logs.recordSet($0.plannedLog)) })
    var cleared = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])[1]
    cleared.completed = false
    cleared.assumed = false
    cleared.filledBy = nil
    let later = completedAt.addingTimeInterval(60)
    try queue.enqueue(
      dayID: day.id, trainingDate: day.date, draft: cleared, recordedAt: later)
    await queue.drain()
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: logs, setSyncQueue: queue, now: { later })
    await model.load(dayID: day.id, studentID: student)
    let row = try #require(model.currentDrafts?[1])
    #expect(row.needsTrainingResult && row.filledBy == nil)
    #expect(model.canWriteRow(row))
    #expect(model.openSetCount(for: day) == 2)
  }
}

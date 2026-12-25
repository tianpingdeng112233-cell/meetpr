import CoreModels
import Foundation
import Testing

@testable import StudentKit

extension ExerciseAdvanceTests {
  @Test(arguments: [1, 4])
  func batchSavesExtraFirstAndOnlyFinishesAfterSuccess(failingAttempt: Int) async throws {
    let day = plan.days[0]
    let logs = FailOnceTrainingLogRepository(failingAttempt: failingAttempt)
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: logs)
    await model.load(dayID: day.id, studentID: student)
    model.enterTrainingPage()
    let first = try #require(model.allDaySheet.first)
    try #require(first.rows.count == 3)
    model.addExtraSet(exerciseID: first.id, copyLastVisible: true)
    let extra = try #require(model.currentDrafts?.last)
    try #require(extra.isExtra)
    #expect(await !model.toggleAllDayExercise(first.id))
    #expect(await logs.attemptedSlots().first?.1 == extra.prescribed.setIndex)
    #expect(model.currentDay?.completedAt == nil)
    #expect(model.completionPhase == nil)
    #expect(model.expandedAllDayExerciseID == first.id)
    #expect(await model.toggleAllDayExercise(first.id))
    #expect(await logs.storedLogs().count == 4)
    #expect(model.completionPhase == .celebration)
    #expect(model.expandedAllDayExerciseID == nil)
  }

  @Test func finalBatchStillCelebratesWhenServerCompletesWithLastWrite() async throws {
    let day = plan.days[0]
    let store = TestStudentPlanStore(seed: [student: plan])
    let logs = HookedTrainingLogRepository()
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: store), logs: logs)
    await model.load(dayID: day.id, studentID: student)
    model.enterTrainingPage()
    let first = try #require(model.allDaySheet.first)
    for row in first.rows.dropLast() { await model.cycleSetResult(id: row.id) }
    try #require(model.restTimer != nil)
    let completed = StudentPlanView(
      cycleID: plan.cycleID, weekIndex: plan.weekIndex, startDate: plan.startDate,
      days: plan.days.map {
        $0.id == day.id ? $0.replacingCompletion(completedAt: .now, source: "auto") : $0
      })
    await logs.setOnRecord { [student] in
      await store.savePublishedProjection(completed, forStudent: student)
    }
    #expect(await model.toggleAllDayExercise(first.id))
    #expect(model.currentDay?.completionSource == "auto")
    #expect(model.completionPhase == .celebration)
    #expect(model.restTimer == nil)
    #expect(model.expandedAllDayExerciseID == nil)
  }

  @Test func overlappingLastTwoWritesScheduleOnlyOneAdvance() async throws {
    let logs = HookedTrainingLogRepository()
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: logs)
    await model.load(dayID: plan.days[3].id, studentID: student)
    model.enterTrainingPage()
    let first = try #require(model.allDaySheet.first)
    let lastTwo = first.rows.suffix(2)
    let penultimate = try #require(lastTwo.first)
    let last = try #require(lastTwo.last)
    let next = model.allDaySheet[1].id
    let write = SetSyncTestClock()
    let delay = SetSyncTestClock()
    var waits = 0
    model.exerciseAdvanceSleep = { _ in
      waits += 1
      await delay.sleep()
    }
    for row in first.rows.dropLast(2) { await model.cycleSetResult(id: row.id) }
    await logs.setOnRecord { await write.sleep() }
    let pending = Task { await model.cycleSetResult(id: penultimate.id) }
    await write.waitUntilSleeping()
    #expect(model.finishingExerciseID == nil)
    // The main actor releases the first write only once the second submission suspends.
    Task { write.advance() }
    await model.cycleSetResult(id: last.id)
    await pending.value
    try #require(model.finishingExerciseID == first.id)
    await delay.waitUntilSleeping()
    delay.advance()
    try await waitForSetSync { model.finishingExerciseID == nil }
    #expect(waits == 1)
    #expect(model.expandedAllDayExerciseID == next)
    #expect(model.exerciseScrollTarget == next)
  }
}

import CoreModels
import Foundation
import Testing

@testable import StudentKit

extension FailureRepsTests {
  @Test(arguments: [true, false])
  func firstValidCountRecordsOnlyOnClose(complete: Bool) async throws {
    let plan = try plan()
    let group = plan.days[0].exercises[0]
    let repo = InMemoryE1RMRepository()
    let logs = InMemoryStudentTrainingLogRepository(completeHistory: complete)
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: logs, e1rm: repo)
    await model.load(dayID: plan.days[0].id, studentID: student)
    let pad = WorkoutKeypadSession()
    await model.cycleSetResult(id: sets[0].id, keypad: pad)
    pad.update("2")
    let row = try #require(model.currentDrafts?.first)
    pad.openAllDay(draft: row, viewModel: model, field: .weight)
    await model.load(dayID: plan.days[0].id, studentID: student)
    #expect(model.currentDrafts?.first?.actualReps == 2)
    #expect(try await repo.prEvents(studentId: student, since: .distantPast).isEmpty)
    pad.openAllDay(draft: row, viewModel: model, field: .reps)
    pad.update("20")
    pad.dismiss()
    try await waitForChange {
      try await logs.fetchLogsForExercise(studentID: student, planExerciseID: group.id)
        .first { $0.setIndex == 0 }?.reps == 20
    }
    try await waitForChange {
      try await repo.prEvents(studentId: student, since: .distantPast).count == 1
    }
    #expect(try await repo.fetchHistory(studentId: student, exerciseId: group.exercise.id).isEmpty)
    #expect(try await repo.prEvents(studentId: student, since: .distantPast).count == 1)
    model.updateReps(rowIndex: 0, reps: nil)
    try #require(await model.saveAllDayRow(rowIndex: 0))
    #expect(try await repo.prEvents(studentId: student, since: .distantPast).isEmpty)
    #expect(try await repo.fetchWeightBaselines(studentId: student).isEmpty)
  }
}

extension FailureRepsTests {
  @Test(arguments: [true, false])
  func digitsSaveAtOnceButRecordOnceAfterClose(offline: Bool) async throws {
    let plan = try plan()
    let repo = InMemoryE1RMRepository()
    let logs = InMemoryStudentTrainingLogRepository()
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) { record in
      .planned(try await logs.recordSet(record.plannedLog))
    }
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: logs, e1rm: repo, setSyncQueue: queue)
    await model.load(dayID: plan.days[0].id, studentID: student)
    let pad = WorkoutKeypadSession()
    await model.cycleSetResult(id: sets[0].id, keypad: pad)
    for text in ["2", "20"] {
      pad.update(text)
      await model.allDaySave?.value
      #expect(queue.records.last?.plannedLog.reps == Int(text))
      if !offline { await queue.drain() }
    }
    #expect(try await repo.prEvents(studentId: student, since: .distantPast).isEmpty)
    pad.dismiss()
    await queue.drain()
    try await waitForChange {
      try await repo.prEvents(studentId: student, since: .distantPast).count == 1
    }
    let group = plan.days[0].exercises[0]
    // Twenty reps set a weight record but are past the e1RM limit. Two must leave nothing behind.
    #expect(try await repo.fetchHistory(studentId: student, exerciseId: group.exercise.id).isEmpty)
  }

  @Test func refreshDuringTypingLeavesNoPartialRecord() async throws {
    let plan = try plan()
    let repo = InMemoryE1RMRepository()
    let logs = InMemoryStudentTrainingLogRepository(completeHistory: true)
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: logs, e1rm: repo)
    await model.load(dayID: plan.days[0].id, studentID: student)
    let pad = WorkoutKeypadSession()
    await model.cycleSetResult(id: sets[0].id, keypad: pad)
    pad.update("5")
    await model.allDaySave?.value
    let exercise = plan.days[0].exercises[0].exercise
    func expectNothing() async throws {
      #expect(try await repo.fetchHistory(studentId: student, exerciseId: exercise.id).isEmpty)
      #expect(try await repo.prEvents(studentId: student, since: .distantPast).isEmpty)
    }
    await model.load(dayID: plan.days[0].id, studentID: student)
    try await expectNothing()
    pad.update("")
    await model.allDaySave?.value
    pad.dismiss()
    await model.allDaySave?.value
    #expect(model.currentDrafts?.first?.logReps == 0)
    try await expectNothing()
  }

  @Test func changingWeightKeepsALegacySingle() async throws {
    let plan = try plan()
    let group = plan.days[0].exercises[0]
    let logs = InMemoryStudentTrainingLogRepository(seed: [
      StudentSetLog(
        id: UUID(), studentID: student, planExerciseID: group.id, setIndex: 0, loggedAt: .now,
        weightKg: 100, reps: 1, completed: true)
    ])
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: logs, e1rm: InMemoryE1RMRepository())
    await model.load(dayID: plan.days[0].id, studentID: student)
    let draft = try #require(model.currentDrafts?.first)
    #expect(draft.enteredReps == nil && draft.logReps == 1)
    model.updateWeight(rowIndex: 0, weight: 105)
    try #require(await model.saveAllDayRow(rowIndex: 0))
    let saved = try await logs.fetchLogsForExercise(
      studentID: student, planExerciseID: group.id
    ).first
    #expect(saved?.reps == 1 && saved?.weightKg == 105)
  }
}

extension FailureRepsTests {
  @Test func unfinishedLegacyExtraStaysBlankWhenChecked() async throws {
    let plan = try plan()
    let group = plan.days[0].exercises[0]
    let logs = InMemoryStudentTrainingLogRepository(seed: [
      StudentSetLog(
        id: UUID(), studentID: student, planExerciseID: group.id,
        setIndex: group.prescribedSets.count, loggedAt: .now, weightKg: 100, reps: 1,
        completed: false)
    ])
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: logs, e1rm: InMemoryE1RMRepository())
    await model.load(dayID: plan.days[0].id, studentID: student)
    let extra = try #require(model.currentDrafts?.first { $0.isExtra })
    #expect(extra.actualReps == nil && extra.logReps == 0)
  }

  @Test func legacySingleKeepsCalendarVolumeAndHidesItsSource() throws {
    let group = try exercise()
    let log = StudentSetLog(
      id: UUID(), studentID: student, planExerciseID: group.id, setIndex: 0,
      loggedAt: .now, weightKg: 100, reps: 1, toFailure: true, completed: true)
    let row = CalendarSet(plan: group.prescribedSets[0], log: log)
    #expect(row.reps == nil && row.volume == 100)
    let point = E1RMHistoryPoint(
      id: UUID(), studentId: student, exerciseId: group.exercise.id, setLogId: log.id,
      computedAt: .now, e1RMKg: 100, sourceWeightKg: 100, sourceReps: 1, sourceRPE: 10)
    #expect(GrowthE1RMDetail(point: point, logs: [log], days: []).missingFailureReps)
  }

  @Test func clearingAHighRepSetAlsoDropsItsWeightBaseline() async throws {
    let plan = try plan()
    let repo = InMemoryE1RMRepository()
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: InMemoryStudentTrainingLogRepository(completeHistory: true), e1rm: repo)
    await model.load(dayID: plan.days[0].id, studentID: student)
    let pad = WorkoutKeypadSession()
    await model.cycleSetResult(id: sets[0].id, keypad: pad)
    pad.update("20")
    pad.dismiss()
    await model.allDaySave?.value
    try await waitForChange {
      try await repo.fetchWeightBaselines(studentId: student).count == 1
    }
    // With a heavier registered max this set would not be a record, only the baseline.
    let baselines = try await repo.fetchWeightBaselines(studentId: student)
    try await repo.replaceHistory(
      studentId: student, with: [], weightBaselines: baselines, prEvents: [])
    model.updateReps(rowIndex: 0, reps: nil)
    try #require(await model.saveAllDayRow(rowIndex: 0))
    #expect(try await repo.fetchWeightBaselines(studentId: student).isEmpty)
  }
}

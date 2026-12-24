import CoreModels
import Foundation
import RepositoryContracts
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor
struct AllDayWeightRangeTests {
  private let student = StudentDemoSeed.studentID
  private let now = Date(timeIntervalSince1970: 1_800_000_000)
  private let logs = InMemoryStudentTrainingLogRepository()

  private let firstSlot = UUID()
  private let benchID = UUID()
  private var yesterday: Date { now.addingTimeInterval(-86_400) }

  private func load(
    historyStore: (any E1RMRepository)? = nil, records: (any StudentTrainingLogRepository)? = nil,
    previous: [StudentPlanDay] = []
  ) async -> TodayWorkoutViewModel {
    let bench = Exercise(
      id: benchID, name: "Bench", exerciseType: .mainLift, mainLiftFamily: .bench,
      isCompetitionLift: true, muscleGroups: [], equipment: [], createdAt: now)
    let slots = (0...1).map { order in
      StudentPlanExercise(
        id: order == 0 ? firstSlot : UUID(), exercise: bench, sequenceIndex: order,
        prescribedSets: [
          .init(id: UUID(), setIndex: 0, reps: 3, rpe: 8),
          .init(id: UUID(), setIndex: 1, intensity: .rpeRange(7, 8), reps: 3),
          .init(id: UUID(), setIndex: 2, weightKg: 100, reps: 3, rpe: 8),
        ])
    }
    let day = StudentPlanDay(id: UUID(), date: now, exercises: slots)
    let plan = StudentPlanView(
      cycleID: UUID(), weekIndex: 1, startDate: now, days: previous + [day])
    let history = E1RMHistoryPoint(
      id: UUID(), studentId: student, exerciseId: UUID(), family: .bench, setLogId: UUID(),
      computedAt: now.addingTimeInterval(-86_400), e1RMKg: 133.3, sourceWeightKg: 115,
      sourceReps: 3, sourceRPE: 8)
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(
        store: TestStudentPlanStore(seed: [student: plan]), now: { [now] in now }),
      logs: records ?? logs, e1rm: historyStore ?? InMemoryE1RMRepository(seedPoints: [history]),
      now: { [now] in now })
    await model.load(dayID: day.id, studentID: student)
    return model
  }

  @Test func automaticEditorsFollowTheResultAndKeepOneFocus() async throws {
    let model = await load()
    let pad = WorkoutKeypadSession()
    let rows = try #require(model.currentDrafts)
    func hint(_ index: Int) -> AllDayWeightHint? {
      model.currentDrafts.flatMap { model.allDayWeightHint(for: $0[index]) }
    }
    #expect(hint(0)?.weight == "112.5–117.5 kg")
    #expect(hint(1)?.effort == "7–8")
    #expect(hint(2) == nil)
    #expect(hint(3)?.weight == "112.5–117.5 kg")
    #expect(pad.current == nil)
    #expect(rows[0].actualWeight == nil)
    #expect(rows[1].actualRPE == nil)
    pad.openAllDay(draft: rows[1], viewModel: model, field: .reps)
    #expect(pad.current?.field == .reps)
    pad.openAllDay(draft: rows[0], viewModel: model, field: .weight)
    #expect(pad.field(for: rows[1].id) == nil)
    #expect(pad.previewText == "")
    pad.update("115")
    #expect(hint(0) != nil)
    #expect(hint(0)?.title == nil)
    pad.update("")
    pad.dismiss()
    #expect(model.currentDrafts?[0].actualWeight == nil)
    #expect(hint(0)?.title == StudentStrings.replacing(.suggestedRPE, values: ["8"]))
    model.updateEffort(rowIndex: 0, rpe: 9, rir: nil)
    #expect(hint(0)?.title == StudentStrings.replacing(.suggestedRPE, values: ["8"]))
    model.updateWeight(rowIndex: 0, weight: 115)
    await model.cycleSetResult(id: rows[0].id)
    #expect(hint(0) == nil)
    #expect(hint(3)?.weight == "107.5–115 kg")
    model.updateEffort(rowIndex: 0, rpe: 8, rir: nil)
    #expect(hint(3)?.weight == "112.5–117.5 kg")
    model.updateEffort(rowIndex: 0, rpe: 9, rir: nil)
    await model.cycleSetResult(id: rows[0].id)
    #expect(hint(0) == nil)
    #expect(hint(3)?.weight == "112.5–117.5 kg")
    await model.cycleSetResult(id: rows[0].id)
    #expect(hint(0) != nil)
  }

  @Test func addedSourcesUseCompetitionIdentityAndVisibleOrder() async throws {
    let model = await load()
    let rows = try #require(model.currentDrafts)
    func saveLast(weight: Decimal) async throws {
      let index = try #require(model.currentDrafts?.indices.last)
      model.updateWeight(rowIndex: index, weight: weight)
      model.updateReps(rowIndex: index, reps: 3)
      model.updateEffort(rowIndex: index, rpe: 9, rir: nil)
      #expect(await model.saveAllDayRow(rowIndex: index, completed: true))
      let source = try #require(model.currentDrafts?.last)
      #expect(model.allDayWeightHint(for: source) == nil)
    }

    model.addExtraSet(exerciseID: rows[3].planExerciseID)
    try await saveLast(weight: 115)
    #expect(model.allDayWeightHint(for: rows[0])?.weight == "107.5–115 kg")
    for competition in [false, true] {
      model.addStudentExercise(
        Exercise(
          id: UUID(), name: competition ? "Bench" : "Paused bench",
          exerciseType: competition ? .mainLift : .mainLiftVariation, mainLiftFamily: .bench,
          isCompetitionLift: competition, muscleGroups: [], equipment: [], createdAt: now))
      try await saveLast(weight: 100)
      let expected = competition ? "95–100 kg" : "107.5–115 kg"
      #expect(model.allDayWeightHint(for: rows[0])?.weight == expected)
    }
  }

  @Test func expandedRowPresentsFieldsOnlyForEditablePendingSuggestions() async throws {
    let model = await load()
    func editors(_ index: Int, editable: Bool = true) throws -> Int {
      let draft = try #require(model.currentDrafts?[index])
      let row = AllDaySetRow(draft: draft, viewModel: model, editable: editable, onVideo: {})
      return try row.inspect().findAll(AllDayInlineEditor.self).count
    }
    #expect(try editors(0) == 1)
    #expect(try editors(1) == 1)
    #expect(try editors(2) == 0)
    #expect(try editors(0, editable: false) == 0)
    let draft = try #require(model.currentDrafts?.first)
    await model.cycleSetResult(id: draft.id)
    #expect(try editors(0) == 0)
    await model.cycleSetResult(id: draft.id)
    #expect(try editors(0) == 0)
    await model.cycleSetResult(id: draft.id)
    #expect(try editors(0) == 1)
  }

  @Test func emptyHintsNeverEnterTheRecordedValues() async throws {
    let model = await load()
    let rows = try #require(model.currentDrafts)
    #expect(model.allDayWeightHint(for: rows[1]) != nil)
    #expect(model.makeQuickLogPlan()?.rows[0].draft.actualWeight == nil)
    #expect(await model.ensureLoggedSetID(rowIndex: 0) != nil)
    await model.cycleSetResult(id: rows[1].id)
    let saved = try await logs.fetchLogsForExercise(
      studentID: student, planExerciseID: rows[0].planExerciseID)
    #expect(saved.count == 2)
    #expect(saved.allSatisfy { $0.weightKg == nil })
    #expect(saved.first { $0.setIndex == 1 }?.rpe == nil)
    await model.cycleSetResult(id: rows[1].id)
    let failed = try await logs.fetchLogsForExercise(
      studentID: student, planExerciseID: rows[0].planExerciseID)
    #expect(failed.contains { $0.failed && $0.weightKg == nil })
    #expect(await model.completeCurrentDay())
    let completed = try #require(model.currentDrafts)
    #expect(completed[3].filledBy == "hold")
    #expect(completed[3].actualWeight == nil)
    #expect(model.allDayWeightHint(for: completed[3]) == nil)
  }
}

extension AllDayWeightRangeTests {
  private func point(
    _ id: UUID, exercise: UUID = UUID(), base: Double = 133.3, origin: E1RMPointOrigin = .logged
  )
    -> E1RMHistoryPoint
  {
    E1RMHistoryPoint(
      id: UUID(), studentId: student, exerciseId: exercise, family: .bench, setLogId: id,
      computedAt: yesterday, e1RMKg: base, sourceWeightKg: 115, sourceReps: 3, sourceRPE: 8,
      origin: origin)
  }

  private func record(
    _ id: UUID, slot: UUID = UUID(), weight: Decimal? = 115, coach: Decimal? = nil,
    completed: Bool = true, failed: Bool = false, warmup: Bool = false
  ) -> StudentSetLog {
    StudentSetLog(
      id: id, studentID: student, planExerciseID: slot, exerciseID: benchID, setIndex: 0,
      loggedAt: slot == firstSlot ? now : yesterday, weightKg: weight, reps: 3, rpe: 8,
      coachRPE: coach, completed: completed, failed: failed, isWarmup: warmup)
  }

  @Test func knownInvalidRecordsCannotOutrankAnOfflinePoint() async throws {
    let invalid = [
      record(UUID(), weight: 0), record(UUID(), weight: nil), record(UUID(), weight: -5),
      record(UUID(), completed: false), record(UUID(), failed: true), record(UUID(), warmup: true),
    ]
    let added = StudentAddedSetLog(
      id: UUID(), studentID: student, exerciseID: benchID, setIndex: 0, loggedAt: yesterday,
      weightKg: 150, reps: 3, rpe: 8, completed: true, failed: true)
    let high = (invalid.map(\.id) + [added.id]).map { point($0, base: 200) }
    let model = await load(
      historyStore: InMemoryE1RMRepository(seedPoints: high + [point(UUID())]),
      records: InMemoryStudentTrainingLogRepository(seed: invalid, added: [added]))
    let row = try #require(model.currentDrafts?.first)
    #expect(model.allDayWeightHint(for: row)?.weight == "112.5–117.5 kg")
  }

  @Test func sameDayRefreshUsesLatestCalibrationWithoutOverwritingInput() async throws {
    for slot in [firstSlot, UUID()] {
      let id = UUID()
      let store = InMemoryStudentTrainingLogRepository(seed: [record(id, slot: slot)])
      let history = InMemoryE1RMRepository(seedPoints: [point(id)])
      let model = await load(historyStore: history, records: store)
      let day = try #require(model.currentDay)
      let row = try #require(model.currentDrafts?[3])
      #expect(model.allDayWeightHint(for: row)?.weight == "112.5–117.5 kg")
      model.updateWeight(rowIndex: 1, weight: 122)
      try await store.recordSet(record(id, slot: slot, coach: 9))
      await model.refreshCurrentPlan(dayID: day.id, studentID: student)
      #expect(model.allDayWeightHint(for: row)?.weight == "107.5–115 kg")
      #expect(model.currentDrafts?[1].actualWeight == 122)
      let stored = try await history.fetchHistory(studentId: student, family: .bench)
      #expect(stored.first?.e1RMKg == 133.3)
    }
  }
}

extension AllDayWeightRangeTests {
  @Test func repairedHistoryReachesVisibleRowsBeforeAnotherRefresh() async throws {
    let log = StudentAddedSetLog(
      id: UUID(), studentID: student, planDayID: UUID(), exerciseID: benchID, setIndex: 0,
      loggedAt: yesterday, weightKg: 115, reps: 3, rpe: 9, completed: true)
    let model = await load(
      historyStore: InMemoryE1RMRepository(), records: RangeLedger(log: log))
    let row = try #require(model.currentDrafts?.first)
    #expect(model.allDayWeightHint(for: row)?.weight == "107.5–115 kg")
  }
}

private struct RangeLedger: StudentAddedLogRepository {
  let log: StudentAddedSetLog

  func fetchAllLogs(studentID: UUID, in range: ClosedRange<Date>) async throws -> StudentWorkoutLogs
  {
    StudentWorkoutLogs(
      planned: [], added: range.contains(log.loggedAt) ? [log] : [], isCompleteLedger: true)
  }

  func fetchLogs(studentID: UUID, in dateRange: ClosedRange<Date>) async throws -> [StudentSetLog] {
    []
  }

  func fetchLogsForExercise(studentID: UUID, planExerciseID: UUID) async throws -> [StudentSetLog] {
    []
  }

  func recordSet(_ log: StudentSetLog) async throws -> StudentSetLog { log }
  func recordAddedSet(_ log: StudentAddedSetLog) async throws -> StudentAddedSetLog { log }
  func deleteAddedSet(id: UUID, studentID: UUID, videoID: UUID?) async throws {}
}

extension AllDayWeightRangeTests {
  @Test func catalogVariationCannotOutrankUnknownImportedBench() async throws {
    let paused = Exercise(
      id: UUID(), name: "Paused bench", exerciseType: .mainLiftVariation, mainLiftFamily: .bench,
      isCompetitionLift: false, muscleGroups: [], equipment: [], createdAt: yesterday)
    let slot = StudentPlanExercise(
      id: UUID(), exercise: paused, sequenceIndex: 0,
      prescribedSets: [.init(id: UUID(), setIndex: 0, reps: 3, rpe: 8)])
    let prior = StudentPlanDay(id: UUID(), date: yesterday, exercises: [slot])
    let added = StudentAddedSetLog(
      id: UUID(), studentID: student, planDayID: prior.id, exerciseID: paused.id,
      setIndex: 0, loggedAt: yesterday, weightKg: 170, reps: 3, rpe: 8, completed: true)
    let history = InMemoryE1RMRepository(seedPoints: [
      point(added.id, exercise: paused.id, base: 200), point(UUID(), origin: .imported),
    ])
    let model = await load(
      historyStore: history, records: InMemoryStudentTrainingLogRepository(added: [added]),
      previous: [prior])
    let row = try #require(model.currentDrafts?.first)
    #expect(model.allDayWeightHint(for: row)?.weight == "112.5–117.5 kg")
  }
}

extension AllDayWeightRangeTests {
  @Test func resultTapKeepsTheEditorOfARowThatNeverHadAHint() async throws {
    let model = await load(historyStore: InMemoryE1RMRepository())
    let id = try #require(model.currentDrafts?.first?.id)
    await model.cycleSetResult(id: id)
    let checked = try #require(model.currentDrafts?.first)
    try #require(checked.completed && checked.actualWeight == nil)
    let pad = WorkoutKeypadSession()
    pad.openAllDay(draft: checked, viewModel: model, field: .reps)
    let row = AllDaySetRow(draft: checked, viewModel: model, editable: true, onVideo: {})
      .environment(pad)
    try row.inspect().find(viewWithAccessibilityIdentifier: "allDay.result.\(id)").button().tap()
    #expect(pad.current != nil)
  }

  @Test func resultTapOnReopenedSetClosesOnlyTheSuggestedEditor() async throws {
    for index in [0, 2] {
      let model = await load()
      let id = try #require(model.currentDrafts?[index].id)
      await model.cycleSetResult(id: id)
      let checked = try #require(model.currentDrafts?[index])
      try #require(checked.completed)
      let pad = WorkoutKeypadSession()
      pad.openAllDay(draft: checked, viewModel: model, field: .weight)
      let row = AllDaySetRow(draft: checked, viewModel: model, editable: true, onVideo: {})
        .environment(pad)
      let view = try row.inspect()
      try #require(view.findAll(AllDayInlineEditor.self).count == 1)
      try view.find(viewWithAccessibilityIdentifier: "allDay.result.\(id)").button().tap()
      #expect((pad.current == nil) == (index == 0))
      for _ in 0..<100 where model.currentDrafts?[index].failed != true {
        try await Task.sleep(for: .milliseconds(10))
      }
      let failed = try #require(model.currentDrafts?[index])
      #expect(failed.failed)
      let updated = AllDaySetRow(draft: failed, viewModel: model, editable: true, onVideo: {})
        .environment(pad)
      let editors = try updated.inspect().findAll(AllDayInlineEditor.self)
      #expect(editors.count == (index == 0 ? 0 : 1))
    }
  }
}

extension AllDayWeightRangeTests {
  @Test func historyCancellationKeepsLastRangeButReadFailureFallsBack() async throws {
    let history = ReconciliationSpyE1RMRepository(
      backing: InMemoryE1RMRepository(seedPoints: [point(UUID())]))
    let model = await load(historyStore: history)
    let day = try #require(model.currentDay)
    let row = try #require(model.currentDrafts?.first)
    let cancellations: [any Error] = [CancellationError(), URLError(.cancelled)]
    for error in cancellations {
      await history.setFamilyFetchError(error)
      await model.refreshCurrentPlan(dayID: day.id, studentID: student)
      #expect(model.allDayWeightHint(for: row)?.weight == "112.5–117.5 kg")
      let fresh = await load(historyStore: history)
      #expect(fresh.state == .idle)
    }
    await history.setFamilyFetchError(URLError(.cannotOpenFile))
    await model.refreshCurrentPlan(dayID: day.id, studentID: student)
    #expect(model.currentDay?.id == day.id)
    #expect(model.allDayWeightHint(for: row) == nil)
  }
}

extension AllDayWeightRangeTests {
  @Test func clearingUsesTheNumericRangeEvenWhenItsTextIsHidden() async throws {
    let model = await load()
    model.updateWeight(rowIndex: 0, weight: 115)
    let rows = try #require(model.currentDrafts)
    #expect(model.allDayWeightHint(for: rows[0])?.weight == nil)
    #expect(model.allDayWeightRange(for: rows[0]) == 112.5...117.5)
    #expect(model.allDayWeightRange(for: rows[2]) == nil)
    for index in [0, 2] {
      let pad = WorkoutKeypadSession()
      pad.openAllDay(draft: rows[index], viewModel: model, field: .weight)
      pad.update("")
      pad.dismiss()
    }
    #expect(model.currentDrafts?[0].actualWeight == nil)
    #expect(model.currentDrafts?[2].actualWeight == 100)
    let noHistory = await load(historyStore: InMemoryE1RMRepository())
    let first = try #require(noHistory.currentDrafts?.first)
    #expect(noHistory.allDayWeightRange(for: first) == nil)
  }
}

extension AllDayWeightRangeTests {
  @Test func demoRangesAgreeWithReplayedSetsAndKeepEachLoadMode() throws {
    let date = Date()
    let day = StudentPlanDay(
      id: UUID(), date: date, exercises: TrainingFlowDemoScenario.weightRangeExercises(date: date))
    let prior = TrainingFlowDemoScenario.weightRangeHistoryDay(
      StudentPlanDay(id: UUID(), date: date.addingTimeInterval(-86_400), exercises: []))
    let history = TrainingFlowDemoScenario.rangeHistory(studentID: student)
    let rows = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
    try #require(rows.count == 13)
    #expect(rows[0].prescribed.loadMode == .rpe)
    #expect(rows[4].prescribed.loadMode == .rpeRange)
    #expect(rows[7].prescribed.loadMode == .fixedWeight)
    #expect(rows[10].prescribed.loadMode == .rpe)
    for (index, expected) in [(0, 112.5...117.5), (4, 172.5...187.5)] {
      let row = rows[index]
      let source = try #require(history.first { $0.exerciseId == row.exerciseID })
      let slot = try #require(prior.exercises.first { $0.exercise.id == row.exerciseID })
      let set = try #require(slot.prescribedSets.first)
      #expect(set.id == source.setLogId)
      #expect(set.weightKg == Decimal(source.sourceWeightKg))
      #expect(set.reps == source.sourceReps)
      #expect(
        RPEWeightRange.suggest(
          for: row, today: rows, history: history, unit: .kg, now: date) == expected)
    }
  }
}

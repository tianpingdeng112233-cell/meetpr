import Analytics
import DesignSystem
import Foundation
import RepositoryContracts
import Testing
import ViewInspector

@testable import StudentKit

@MainActor
struct WorkoutKeypadSessionTests {
  @Test func advancesAcrossRowsAndSkipsUnavailableFields() async {
    let first = UUID()
    let second = UUID()
    let session = WorkoutKeypadSession()
    var values: [String] = []
    let cells = [
      WorkoutKeypadCell(rowID: first, field: .weight, value: "20"),
      WorkoutKeypadCell(rowID: first, field: .reps, value: "8"),
      WorkoutKeypadCell(rowID: first, field: .rpe, value: ""),
      WorkoutKeypadCell(rowID: second, field: .reps, value: "10"),
      WorkoutKeypadCell(rowID: second, field: .rir, value: "2"),
    ]
    session.open(cells: cells, at: cells[0].id) { _, value in
      values.append(value)
    }
    session.commit("7.5")
    #expect(session.current?.field == .reps)
    session.commit("12")
    #expect(session.current?.field == .rpe)
    session.commit("9.5")
    #expect(session.current?.rowID == second)
    #expect(session.current?.field == .reps)
    session.commit("10")
    #expect(session.next == nil)
    session.commit("0")
    #expect(session.current == nil)
    #expect(values == ["7.5", "12", "9.5", "0"])
  }
  @Test func cancelAndEmptyCommitsPreserveRequiredFieldsAndClearEffort() async {
    let session = WorkoutKeypadSession()
    let rowID = UUID()
    var values: [String] = []
    let cells = [
      WorkoutKeypadCell(rowID: rowID, field: .weight, value: "7.5"),
      WorkoutKeypadCell(rowID: rowID, field: .reps, value: "8"),
      WorkoutKeypadCell(rowID: rowID, field: .rpe, value: "9.5"),
      WorkoutKeypadCell(rowID: UUID(), field: .rir, value: "2"),
    ]
    session.open(cells: cells, at: cells[0].id) { _, value in
      values.append(value)
    }
    session.dismiss()
    #expect(values.isEmpty)
    #expect(session.current == nil)
    session.open(cells: cells, at: cells[0].id) { _, value in
      values.append(value)
    }
    for _ in cells { session.commit("") }
    #expect(values == ["7.5", "8", "", ""])
    #expect(session.current == nil)
  }

  @Test func invalidValueDoesNotAdvanceOrCommit() async {
    let session = WorkoutKeypadSession()
    let cell = WorkoutKeypadCell(rowID: UUID(), field: .rpe, value: "8")
    var value: String?
    session.open(cells: [cell], at: cell.id) { _, text in
      value = text
    }
    session.commit("10.5")
    #expect(session.current?.id == cell.id)
    #expect(value == nil)
  }
  @Test func realRowCellsPreserveUnitsSkipEffortAndSaveTrailingDecimal() async throws {
    let fixture = try await accessoryFixture(logs: InMemoryStudentTrainingLogRepository())
    var row = AccessoryRow(
      draft: try #require(fixture.model.currentDrafts?.first), previous: nil, unit: .lb)
    let loadCells = WorkoutKeypadCell.cells(row: row, name: "Row", number: 2, includesEffort: false)
    #expect(loadCells.map(\.field) == [.weight, .reps])
    #expect(loadCells.first?.unit == "LB")
    row.input.effortMode = .rir
    let cells = WorkoutKeypadCell.cells(row: row, name: "Row", number: 2, includesEffort: true)
    #expect(cells.map(\.field) == [.weight, .reps, .rir])
    let session = WorkoutKeypadSession()
    session.open(cells: cells, at: cells[0].id) { cell, value in
      row.setKeypadValue(value, field: cell.field)
    }
    session.commit("7.")
    #expect(row.input.weight == "7")
    #expect(row.isWritable)
    session.commit("100")
    #expect(session.current?.id.field == .reps)
    session.commit("99")
    #expect(row.reps == 99)
    session.commit("0")
    #expect(row.rir == 0)
    #expect(session.current == nil)
  }
}

extension WorkoutKeypadSessionTests {
  @Test func weightAndEffortSurviveTypingFillAndCellSwitch() async throws {
    let (model, queue) = try await keypadFixture()
    let row = try #require(model.allDaySheet.first?.rows.first)
    let next = try #require(model.allDaySheet.first?.rows.dropFirst().first)
    let events = EventSample()
    model.telemetry.capture = { events.recorder }
    let pad = WorkoutKeypadSession()
    pad.openAllDay(draft: row, viewModel: model, field: .weight)
    pad.panelTop = 355
    let actions = try #require(pad.allDayActions)
    try tap("digit.1", on: pad)
    try tap("digit.2", on: pad)
    try tap("quick.8", on: pad)
    #expect(pad.previewText == "12")
    #expect(pad.current?.field == .weight)
    #expect(pad.allDayActions === actions)
    #expect(pad.panelTop == 355)
    #expect(model.currentDrafts?.first?.actualWeight == 12)
    #expect(model.currentDrafts?.first?.actualRPE == 8)
    #expect(model.previousAllDayEffort(for: row) == .rpe)
    #expect(events.props("field_edit").map { $0["field"] } == [.enumCase("rpe")])
    let selected = try WorkoutKeypadOverlay(session: pad).inspect()
      .find(viewWithAccessibilityIdentifier: "numberPad.quick.8").button()
    #expect(try selected.accessibilityTraits().contains(.isSelected))
    try selected.tap()
    #expect(events.props("field_edit").count == 1)
    try tap("digit.0", on: pad)
    #expect(pad.previewText == "120")
    try tap("fillDown", on: pad)
    #expect(model.allDaySheet.first?.rows[1].actualWeight == 120)
    #expect(model.allDaySheet.first?.rows[1].actualRPE == next.actualRPE)
    pad.openAllDay(draft: row, viewModel: model, field: .rpe)
    #expect(pad.previewText == "8")
    try tap("fillDown", on: pad)
    pad.dismiss()
    #expect(model.allDaySheet.first?.rows[1].actualRPE == 8)
    #expect(model.currentDrafts?.first?.actualWeight == 120)
    #expect(model.currentDrafts?.first?.actualRPE == 8)
    await waitForKeypad { queue.pendingCount > 0 }
  }

  private func tap(_ key: String, on pad: WorkoutKeypadSession) throws {
    try WorkoutKeypadOverlay(session: pad).inspect()
      .find(viewWithAccessibilityIdentifier: "numberPad.\(key)").button().tap()
  }

  private func keypadFixture() async throws -> (TodayWorkoutViewModel, SetSyncQueue) {
    let plan = StudentAddedTestPlan.unsettledDemo()
    let student = StudentDemoSeed.studentID
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) {
      .planned($0.plannedLog)
    }
    let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: InMemoryStudentTrainingLogRepository(), setSyncQueue: queue, effortDefaults: defaults)
    await model.load(dayID: plan.days[0].id, studentID: student)
    return (model, queue)
  }

  private func waitForKeypad(
    _ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation
  ) async {
    let deadline = ContinuousClock.now + .seconds(3)
    while !condition(), ContinuousClock.now < deadline { await Task.yield() }
    #expect(condition(), sourceLocation: sourceLocation)
  }

  @Test func pickBeforeFirstDigitAndDuringRepsPreservesOriginalField() async throws {
    let (model, queue) = try await keypadFixture()
    let row = try #require(model.currentDrafts?.first)
    let pad = WorkoutKeypadSession()
    pad.openAllDay(draft: row, viewModel: model, field: .weight)
    try tap("quick.8.5", on: pad)
    #expect(pad.previewText == pad.current?.value)
    try tap("digit.1", on: pad)
    #expect(pad.previewText == "1")
    try tap("dismiss", on: pad)
    #expect(model.currentDrafts?.first?.actualRPE == 8.5)
    #expect(model.currentDrafts?.first?.actualWeight == 1)

    await waitForKeypad {
      queue.records.contains {
        $0.isPending && $0.draft.actualRPE == 8.5 && $0.draft.actualWeight == 1
      }
    }
    let events = EventSample()
    model.telemetry.capture = { events.recorder }
    pad.openAllDay(draft: row, viewModel: model, field: .rir)
    pad.openAllDay(draft: row, viewModel: model, field: .reps)
    try tap("digit.1", on: pad)
    try tap("quick.0", on: pad)
    #expect(pad.current?.field == .reps)
    #expect(pad.previewText == "1")
    #expect(model.previousAllDayEffort(for: row) == .rir)
    #expect(model.currentDrafts?.first?.actualRPE == nil)
    #expect(events.props("field_edit").map { $0["field"] } == [.enumCase("rir")])
    try tap("digit.2", on: pad)
    try tap("dismiss", on: pad)
    await waitForKeypad {
      queue.records.contains {
        $0.isPending && $0.draft.id == row.id && $0.draft.actualRIR == 0
          && $0.draft.actualReps == 12 && $0.draft.actualWeight == 1
      }
    }
  }

  @Test func titleKeepsSetAndFillMessageSeparateFromExerciseName() async throws {
    let (model, _) = try await keypadFixture()
    let row = try #require(model.currentDrafts?.first)
    let pad = WorkoutKeypadSession()
    pad.openAllDay(draft: row, viewModel: model, field: .weight)
    try tap("fillDown", on: pad)
    let message = try #require(pad.actionMessage)
    let panel = try WorkoutKeypadOverlay(session: pad).inspect()
    _ = try panel.find(text: row.displayExerciseName)
    _ = try panel.find(
      text: " · " + studentCopy("第 1 组", traditional: "第 1 組", english: "Set 1") + " · " + message)
    try tap("quick.8", on: pad)
    #expect(pad.actionMessage == nil)
    pad.dismiss()
    let id = try #require(model.addWarmupSet(exerciseID: row.planExerciseID))
    let warmup = try #require(model.currentDrafts?.first { $0.id == id })
    pad.openAllDay(draft: warmup, viewModel: model, field: .rir)
    let header = try WorkoutKeypadOverlay(session: pad).inspect()
    _ = try header.find(text: "RIR")
    _ = try header.find(
      text: studentCopy(" · 热身第 1 组", traditional: " · 熱身第 1 組", english: " · Warm-up set 1"))
    _ = try header.find(text: studentCopy("完成", traditional: "完成", english: "Done"))
  }

  @Test func doneSettlesWeightAndRunsOneCircleActionEvenOnDoubleTap() async throws {
    let (model, queue) = try await keypadFixture()
    let row = try #require(model.currentDrafts?.first)
    let events = EventSample()
    model.telemetry.capture = { events.recorder }
    let pad = WorkoutKeypadSession()
    pad.openAllDay(draft: row, viewModel: model, field: .weight)
    try tap("digit.1", on: pad)
    try tap("digit.2", on: pad)
    try tap("quick.8", on: pad)
    try tap("digit.0", on: pad)
    let done = try WorkoutKeypadOverlay(session: pad).inspect()
      .find(viewWithAccessibilityIdentifier: "numberPad.done").button()
    try done.tap()
    try done.tap()
    #expect(pad.current == nil)
    #expect(
      events.props("field_edit").map { $0["field"] } == [.enumCase("rpe"), .enumCase("weight")])
    await waitForKeypad { model.inlineCompletionFeedback == 1 }
    #expect(model.restRing.model.phase == .running)
    let saved = try #require(queue.records.first { $0.draft.id == row.id && $0.draft.completed })
    #expect(saved.plannedLog.weightKg == 120)
    #expect(saved.plannedLog.rpe == 8)
    #expect(!saved.plannedLog.failed)
    #expect(events.props("completion").first?["method"] == .enumCase("single"))
    try await Task.sleep(for: .milliseconds(80))
    #expect(model.currentDrafts?.first?.failed == false)
    #expect(model.inlineWarningFeedback == 0)
    #expect(events.props("set_result").map { $0["outcome"] } == [.enumCase("completed")])
  }

  @Test(arguments: [false, true])
  func editingAfterResultCannotCycleAgain(failed: Bool) async throws {
    let (model, queue) = try await keypadFixture()
    let row = try #require(model.currentDrafts?.first)
    let pad = WorkoutKeypadSession()
    pad.openAllDay(draft: row, viewModel: model, field: .weight)
    // The row's circle is still reachable while the keypad is open.
    await model.cycleSetResult(id: row.id)
    if failed { await model.cycleSetResult(id: row.id) }
    let events = EventSample()
    model.telemetry.capture = { events.recorder }
    pad.update("133")
    try tap("done", on: pad)
    #expect(pad.current == nil)
    await waitForKeypad {
      queue.records.contains { $0.isPending && $0.draft.actualWeight == 133 }
    }
    try await Task.sleep(for: .milliseconds(80))
    #expect(events.props("completion").isEmpty)
    #expect(model.currentDrafts?.first?.completed == true)
    #expect(model.currentDrafts?.first?.failed == failed)
    #expect(queue.records.last?.draft.failed == failed)
  }

  @Test func doneOnRowsWithoutCirclesOnlySettlesTheEdit() async throws {
    let (model, queue) = try await keypadFixture()
    let exercise = try #require(model.currentDay?.exercises.first)
    model.addWarmupSet(exerciseID: exercise.id)
    model.addExtraSet(exerciseID: exercise.id)
    let day = try #require(model.currentDay)
    let added = try #require(
      model.planDays.flatMap(\.exercises).first { candidate in
        !day.exercises.contains { $0.exercise.id == candidate.exercise.id }
      })
    model.addStudentExercise(added.exercise)
    let rows = try #require(model.currentDrafts?.filter { $0.isExtra || $0.isStudentAdded })
    #expect(rows.count == 3)
    let events = EventSample()
    model.telemetry.capture = { events.recorder }
    let pad = WorkoutKeypadSession()
    for row in rows {
      pad.openAllDay(draft: row, viewModel: model, field: .weight)
      pad.update("35")
      try tap("done", on: pad)
      #expect(pad.current == nil)
      #expect(model.currentDrafts?.first { $0.id == row.id }?.actualWeight == 35)
    }
    await waitForKeypad {
      rows.allSatisfy { row in
        queue.records.contains {
          $0.isPending && $0.draft.id == row.id && $0.draft.actualWeight == 35
        }
      }
    }
    #expect(events.props("completion").isEmpty)
    #expect(model.inlineCompletionFeedback == 0)
    #expect(queue.records.allSatisfy { !$0.draft.completed && !$0.draft.failed })
  }

  @Test func offlineDoneAndCircleDeliverTheSameResultAfterReconnect() async throws {
    let plan = StudentAddedTestPlan.unsettledDemo()
    let student = StudentDemoSeed.studentID
    let logs = InMemoryStudentTrainingLogRepository()
    var offline = true
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) { record in
      if offline { throw URLError(.notConnectedToInternet) }
      return .planned(try await logs.recordSet(record.plannedLog))
    }
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: logs, setSyncQueue: queue,
      effortDefaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
    await model.load(dayID: plan.days[0].id, studentID: student)
    let group = try #require(model.allDaySheet.first)
    let row = try #require(group.rows.first)
    let other = try #require(group.rows.dropFirst().first)
    let pad = WorkoutKeypadSession()
    pad.openAllDay(draft: row, viewModel: model, field: .weight)
    pad.update("117.5")
    try tap("quick.8.5", on: pad)
    try tap("done", on: pad)
    await waitForKeypad { model.inlineCompletionFeedback == 1 }
    await model.cycleSetResult(id: other.id)
    await queue.drain()
    #expect(queue.isOffline)
    #expect(queue.records.contains { $0.isPending && $0.draft.id == row.id && $0.draft.completed })
    offline = false
    queue.networkRestored()
    await queue.drain()
    #expect(queue.pendingCount == 0)
    let saved = try await logs.fetchLogsForExercise(studentID: student, planExerciseID: group.id)
    #expect(saved.count == 2)
    #expect(saved.allSatisfy { $0.completed && !$0.failed })
    #expect(saved.first?.weightKg == 117.5)
    #expect(saved.first?.rpe == 8.5)
  }
}

import CoreModels
import Foundation
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor
struct FailureRepsTests {
  let student = StudentDemoSeed.studentID
  let sets = (0..<3).map {
    PrescribedSet(id: UUID(), setIndex: $0, setType: .failed, weightKg: 45, reps: 1)
  }

  @Test func onlyFailureTreatsLegacySinglesAsBlank() {
    for type in [SetType.working, .amrap] {
      #expect(!type.isFailure)
      #expect(type.enteredReps(1) == 1)
      #expect(type.enteredReps(0) == 0)
    }
    #expect(SetType.failed.enteredReps(0) == nil)
    #expect(SetType.failed.enteredReps(1) == nil)
    #expect(SetType.failed.enteredReps(12) == 12)
  }

  @Test(arguments: [0, 1]) func restoredQueuePreservesWireCount(_ count: Int) async throws {
    let storage = MemorySetSyncStorage()
    let day = UUID()
    let row = TodayWorkoutViewModel.makeDraft(
      exercise: try exercise(), set: sets[0], existingLogs: [])
    var local = row
    local.completed = true
    local.actualReps = count == 0 ? nil : count
    let queue = try SetSyncQueue(studentID: student, storage: storage) { _ in
      throw URLError(.notConnectedToInternet)
    }
    try queue.enqueue(dayID: day, trainingDate: .now, draft: local)
    var sent: [Int] = []
    let restored = try SetSyncQueue(studentID: student, storage: storage) { record in
      sent.append(record.plannedLog.reps)
      return .planned(record.plannedLog)
    }
    let rows = restored.overlay(dayID: day, drafts: [row])
    #expect(rows.count == 1 && rows.first?.completed == true && rows.first?.enteredReps == nil)
    await restored.drain()
    #expect(sent == [count])
    #expect(restored.pendingCount == 0)
    var server = try #require(restored.overlay(dayID: day, drafts: [row]).first)
    server.actualReps = nil
    _ = restored.overlay(dayID: day, drafts: [server])
    server.actualReps = 12
    #expect(restored.overlay(dayID: day, drafts: [server]).first?.actualReps == 12)
  }

  func exercise() throws -> StudentPlanExercise {
    let seed = try #require(StudentAddedTestPlan.unsettledDemo().days.first?.exercises.first)
    return StudentPlanExercise(
      id: UUID(), exercise: seed.exercise, sequenceIndex: 0, prescribedSets: sets)
  }

  @Test func draftAndLogRoundTrip() throws {
    let group = try exercise()
    let set = sets[0]
    let row = TodayWorkoutViewModel.makeDraft(exercise: group, set: set, existingLogs: [])
    #expect(row.actualReps == nil)
    #expect(StudentFormatting.loadTypeReps(set) == StudentStrings.localized(.loadTypeFailure))
    let log = TodayWorkoutViewModel.makeLog(
      from: row, studentID: student, completed: true, failed: false, loggedAt: .now)
    #expect(log.reps == 0 && log.completed)
    let rows = zip(sets, [12, 1, 0]).map { target, count in
      let saved = StudentSetLog(
        id: UUID(), studentID: student, planExerciseID: group.id, setIndex: target.setIndex,
        loggedAt: .now, weightKg: 45, reps: count, completed: true)
      return TodayWorkoutViewModel.makeDraft(exercise: group, set: target, existingLogs: [saved])
    }
    #expect(rows.map(\.enteredReps) == [12, nil, nil])
    let summary = AllDayExerciseSummary.build(rows: rows, locale: Locale(identifier: "zh-Hans"))
    #expect(summary.segments.map(\.reps) == ["1×12", "2×力竭"])
    #expect(summary.segments.allSatisfy { !$0.shortReps && !$0.repsChanged })
    let extra = try #require(StudentAddedRows.extra(exercise: group, drafts: [rows[0]]))
    #expect(extra.actualReps == nil)
    #expect(extra.prescribed.setType == .failed)
    let accessory = AccessoryRow(draft: row, previous: nil, unit: .kg)
    #expect(accessory.isWritable && accessory.input.reps.isEmpty && accessory.reps == 0)
  }
}

extension FailureRepsTests {
  func plan() throws -> StudentPlanView {
    let first = try exercise()
    let second = StudentPlanExercise(
      id: UUID(), exercise: first.exercise, sequenceIndex: 1,
      prescribedSets: [PrescribedSet(id: UUID(), setIndex: 0, weightKg: 60, reps: 1)])
    let day = StudentPlanDay(id: UUID(), date: .now, exercises: [first, second])
    return StudentPlanView(cycleID: UUID(), weekIndex: 1, startDate: day.date, days: [day])
  }

  func waitForChange(_ condition: @MainActor () async throws -> Bool) async throws {
    let limit = ContinuousClock.now + .seconds(10)
    while try await !condition() {
      try #require(ContinuousClock.now < limit)
      await Task.yield()
    }
  }

  func workout(logs: InMemoryStudentTrainingLogRepository = .init()) async throws
    -> TodayWorkoutViewModel
  {
    let plan = try plan()
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: logs)
    await model.load(dayID: plan.days[0].id, studentID: student)
    model.enterTrainingPage()
    return model
  }

  func checkAllButLast(_ model: TodayWorkoutViewModel) async throws {
    for index in [3, 0, 1] {
      let row = try #require(model.currentDrafts?[index])
      await model.cycleSetResult(id: row.id)
    }
  }

  func tap(_ index: Int, _ model: TodayWorkoutViewModel, _ pad: WorkoutKeypadSession) throws {
    let draft = try #require(model.currentDrafts?[index])
    let row = AllDaySetRow(draft: draft, viewModel: model, editable: true, onVideo: {})
      .environment(pad)
    try row.inspect().find(viewWithAccessibilityIdentifier: "allDay.result.\(draft.id)").button()
      .tap()
  }

  @Test func circleAndDismissAdvanceOnlyForAutomaticKeypad() async throws {
    let model = try await workout()
    let pad = WorkoutKeypadSession()
    let first = try #require(model.allDaySheet.first)
    let next = try #require(model.allDaySheet.last)
    let clock = SetSyncTestClock()
    model.exerciseAdvanceSleep = { _ in await clock.sleep() }
    #expect(pad.current == nil)
    for row in first.rows.dropLast() { await model.cycleSetResult(id: row.id) }
    try tap(2, model, pad)
    try await waitForChange { pad.current != nil }
    try #require(pad.current?.field == .reps)
    #expect(pad.current?.rowID == sets[2].id && pad.previewText == "")
    #expect(model.currentDrafts?[2].completed == true)
    let last = try #require(model.currentDrafts?[2])
    pad.openAllDay(draft: last, viewModel: model, field: .weight)
    pad.openAllDay(draft: last, viewModel: model, field: .rpe)
    pad.openAllDay(draft: last, viewModel: model, field: .reps)
    #expect(model.finishingExerciseID == nil)
    try WorkoutKeypadOverlay(session: pad).inspect()
      .find(viewWithAccessibilityIdentifier: "numberPad.done").button().tap()
    #expect(pad.current == nil)
    #expect(model.currentDrafts?[2].completed == true && model.currentDrafts?[2].failed == false)
    try #require(model.finishingExerciseID == first.id)
    await clock.waitUntilSleeping()
    clock.advance()
    try await waitForChange { model.expandedAllDayExerciseID == next.id }
    try tap(3, model, pad)
    try await waitForChange { model.currentDrafts?[3].completed == true }
    #expect(pad.current == nil)
  }

  @Test func editSameSlotClearAndCycle() async throws {
    let logs = InMemoryStudentTrainingLogRepository()
    let model = try await workout(logs: logs)
    let pad = WorkoutKeypadSession()
    try tap(0, model, pad)
    try await waitForChange { pad.current != nil }
    let id = try #require(model.currentDrafts?.first?.loggedSetID)
    let exerciseID = try #require(model.currentDrafts?.first?.planExerciseID)
    func saved() async throws -> [StudentSetLog] {
      try await logs.fetchLogsForExercise(studentID: student, planExerciseID: exerciseID)
    }
    #expect(try await saved().first?.reps == 0)
    for (text, preview) in [("0", ""), ("01", "1"), ("012", "12")] {
      pad.update(text)
      #expect(pad.previewText == preview)
    }
    pad.update("1")
    pad.update("12")
    pad.dismiss()
    #expect(model.currentDrafts?.first?.actualReps == 12)
    try await waitForChange { try await saved().first?.reps == 12 }
    let records = try await saved()
    #expect(records.map(\.id) == [id])
    #expect(records.first?.completed == true)
    let draft = try #require(model.currentDrafts?.first)
    pad.openAllDay(draft: draft, viewModel: model, field: .reps)
    pad.update("0")
    #expect(pad.previewText == "")
    #expect(model.currentDrafts?.first?.actualReps == nil)
    pad.update("12")
    pad.update("")
    #expect(model.currentDrafts?.first?.actualReps == nil)
    pad.dismiss()
    try await waitForChange { try await saved().first?.reps == 0 }
    pad.openAllDay(draft: draft, viewModel: model, field: .reps)
    try tap(0, model, pad)
    try await waitForChange { model.currentDrafts?.first?.failed == true }
    #expect(pad.current?.field == .reps)
    try tap(0, model, pad)
    try await waitForChange { model.currentDrafts?.first?.needsTrainingResult == true }
    #expect(pad.current == nil)
  }

  @Test(arguments: ["dismiss", "collapse", "switch", "cancel", "add", "checkExtra"])
  func finalAutomaticKeypadDefersCelebration(_ exit: String) async throws {
    let model = try await workout()
    let pad = WorkoutKeypadSession()
    try await checkAllButLast(model)
    try tap(2, model, pad)
    try await waitForChange { pad.current?.rowID == sets[2].id }
    #expect(model.completionPhase == nil)
    let row = try #require(model.currentDrafts?.first)
    switch exit {
    case "collapse":
      model.toggleAllDayExpansion(row.planExerciseID)
      pad.dismiss()
    case "switch":
      pad.openAllDay(draft: row, viewModel: model, field: .weight)
      #expect(model.completionPhase == nil)
      pad.dismiss()
    case "cancel":
      model.leaveTrainingPage()
      pad.cancel()
    case "add", "checkExtra":
      pad.addAllDaySet(viewModel: model)
      let extra = try #require(model.currentDrafts?.last)
      try #require(extra.isExtra && pad.current?.rowID == extra.id)
      pad.openAllDay(draft: extra, viewModel: model, field: .reps)
      model.updateReps(rowIndex: 4, reps: 12)
      _ = await model.saveAllDayRow(rowIndex: 4)
      #expect(model.completionPhase == nil)
      if exit == "checkExtra" {
        await model.cycleSetResult(id: extra.id, keypad: pad)
        #expect(pad.current?.rowID == extra.id)
      }
      pad.dismiss()
    default: pad.dismiss()
    }
    try await waitForChange { model.completionPhase == .celebration }
    #expect(model.expandedAllDayExerciseID == nil)
  }

  @Test func finishTodayLeavesFailureCountsBlank() async throws {
    let model = try await workout()
    #expect(await model.completeCurrentDay())
    #expect(model.automaticRepsRow == nil)
    let drafts = try #require(model.currentDrafts)
    #expect(drafts.map(\.logReps) == [0, 0, 0, 1])
  }

  @Test func filledAndBatchDoNotPrompt() async throws {
    let model = try await workout()
    let pad = WorkoutKeypadSession()
    model.updateReps(rowIndex: 0, reps: 12)
    try tap(0, model, pad)
    try await waitForChange { model.currentDrafts?.first?.completed == true }
    #expect(pad.current == nil)
    let first = try #require(model.allDaySheet.first)
    #expect(await model.toggleAllDayExercise(first.id))
    #expect(pad.current == nil)
  }

  @Test func referencesUseNullOnlyForMissingFailureReps() async throws {
    let plan = try plan()
    let group = plan.days[0].exercises[0]
    let instant = plan.days[0].date
    let logs = [0, 1, 12, 0].enumerated().map { index, reps in
      StudentSetLog(
        id: UUID(), studentID: student, planExerciseID: group.id, setIndex: index,
        loggedAt: instant, weightKg: 45, reps: reps, completed: true)
    }
    func candidates(_ rows: [StudentSetLog]) async throws -> [SetRefV1] {
      let source = TodaySetRefSharingSource(
        studentID: student,
        plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
        logs: InMemoryStudentTrainingLogRepository(seed: rows),
        videoManager: VideoUploadServices.demo().manager, now: { instant })
      return try await source.loadCandidates().map { try SetRefV1.normalizingSource($0.source) }
    }
    let unmarked = StudentSetLog(
      id: UUID(), studentID: student, planExerciseID: group.id, setIndex: 0,
      loggedAt: instant, weightKg: 45, reps: 12, completed: false)
    let unfinished = try await candidates([unmarked])
    #expect(!unfinished.contains { $0.reps == 12 })
    let planned = try await candidates([])
    #expect(planned.filter { $0.reps == nil }.count == 3)
    #expect(planned.last?.reps == 1)
    let saved = try await candidates(logs)
    #expect(saved.contains { $0.reps == 12 })
    let missing = saved.filter { $0.reps == nil }
    try #require(missing.count == 3)
    let data = try JSONEncoder().encode(missing[0])
    #expect(String(data: data, encoding: .utf8)?.contains("\"reps\":null") == true)
    let decoded = try JSONDecoder().decode(SetRefV1.self, from: data)
    #expect(SetRefCanonicalFormatter.firstLine(for: decoded).contains("×-"))
  }
}

extension FailureRepsTests {
  @Test func foregroundPreservesActiveRepsAndExercise() async throws {
    let plan = try plan()
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let logs = InMemoryStudentTrainingLogRepository()
    let model = TodayWorkoutViewModel(plans: plans, logs: logs)
    let day = plan.days[0]
    await model.load(dayID: day.id, studentID: student)
    model.enterTrainingPage()
    let pad = WorkoutKeypadSession()
    try await checkAllButLast(model)
    await model.cycleSetResult(id: sets[2].id, keypad: pad)
    pad.update("12")
    let cell = try #require(pad.current?.id)
    let phase = TestScenePhase()
    let screen = TodayWorkoutView(
      studentID: student, date: day.date, plans: plans, logs: logs, preloadedViewModel: model)
    try await ViewHosting.host(WorkoutScene(content: screen, phase: phase).environment(pad)) {
      try await waitForChange { phase.displayed == .active }
      try #require(pad.current?.id == cell)
      phase.value = .background
      try await waitForChange { phase.displayed == .background }
      #expect(pad.current?.id == cell)
      phase.value = .active
      try await waitForChange { phase.displayed == .active }
      #expect(pad.current?.id == cell && pad.previewText == "12")
      #expect(model.currentDrafts?[2].actualReps == 12)
      #expect(model.expandedAllDayExerciseID == day.exercises[0].id)
      #expect(model.completionPhase == nil)
    }
  }
}

@Observable @MainActor private final class TestScenePhase {
  var value = ScenePhase.active
  var displayed: ScenePhase?
}

private struct WorkoutScene: View {
  let content: TodayWorkoutView
  let phase: TestScenePhase

  var body: some View {
    content.environment(\.scenePhase, phase.value)
      .onChange(of: phase.value, initial: true) { _, value in phase.displayed = value }
  }
}

import CoreModels
import Foundation
import Networking
import RepositoryContracts
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

extension FailureRepsTests {
  @Test func untouchedExtraIsSkippedButCircleRecordsZero() async throws {
    let model = try await workout()
    let group = try #require(model.allDaySheet.first)
    model.addExtraSet(exerciseID: group.id)
    let extra = try #require(model.currentDrafts?.last)
    try #require(extra.isExtra)
    #expect(!model.completionWrites.contains { $0.id == extra.id })
    #expect(await model.toggleAllDayExercise(group.id))
    #expect(model.currentDrafts?.last?.hasSavedRecord == false)
    #expect(model.allDaySheet.first?.node == .completed)
    let summary = AllDayExerciseSummary.build(rows: try #require(model.allDaySheet.first?.rows))
    #expect(summary.segments.map(\.setCount) == [3])
    let pad = WorkoutKeypadSession()
    try tap(4, model, pad)
    try await waitForChange { pad.current?.rowID == extra.id }
    let saved = try #require(model.currentDrafts?.last)
    #expect(saved.completed && saved.hasSavedRecord && saved.logReps == 0)
  }

  @Test func warmupWithoutCopiedCountWaitsForReps() async throws {
    let model = try await workout()
    let group = try #require(model.allDaySheet.first)
    let id = try #require(model.addWarmupSet(exerciseID: group.id))
    let row = try #require(model.currentDrafts?.last)
    try #require(row.id == id && row.actualReps == nil)
    model.updateWeight(rowIndex: 4, weight: 20)
    _ = await model.saveAllDayRow(rowIndex: 4)
    #expect(model.currentDrafts?.last?.hasSavedRecord == false)
    #expect(!model.completionWrites.contains { $0.id == id })
    model.updateReps(rowIndex: 4, reps: 5)
    #expect(await model.saveAllDayRow(rowIndex: 4))
    #expect(model.currentDrafts?.last?.hasSavedRecord == true)
  }

  @Test func heavierBlankDoesNotMaskValidRecord() throws {
    let day = try plan().days[0]
    let group = day.exercises[0]
    var blank = TodayWorkoutViewModel.makeDraft(
      exercise: group, set: sets[0], existingLogs: [])
    blank.completed = true
    blank.actualWeight = 110
    var work = TodayWorkoutViewModel.makeDraft(
      exercise: group, set: .init(id: UUID(), setIndex: 1, weightKg: 105, reps: 5),
      existingLogs: [])
    work.completed = true
    let reference = ExerciseReference(last: nil, best: ExerciseReferenceSet(reps: 5, weightKg: 100))
    let result = WorkoutCompletionPresentation(
      day: day, drafts: [blank, work], references: [group.exercise.id: reference],
      weekCode: "W1", coachName: nil)
    #expect(result.hasPersonalRecord)
    #expect(result.exercises.first?.bestSetText.contains("105kg × 5") == true)
  }

  @Test(arguments: [true, false])
  func changingRepsPreservesBothWeightRecords(queued: Bool) async throws {
    let plan = try plan()
    let exercise = plan.days[0].exercises[0].exercise
    let repo = InMemoryE1RMRepository()
    let logs = InMemoryStudentTrainingLogRepository()
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) { record in
      .planned(try await logs.recordSet(record.plannedLog))
    }
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: logs, e1rm: repo, setSyncQueue: queued ? queue : nil)
    await model.load(dayID: plan.days[0].id, studentID: student)
    for (index, weight) in [(0, 100), (3, 105)] {
      model.updateWeight(rowIndex: index, weight: Decimal(weight))
      model.updateReps(rowIndex: index, reps: 5)
      let row = try #require(model.currentDrafts?[index])
      await model.cycleSetResult(id: row.id)
      await queue.drain()
    }
    let events = try await repo.prEvents(studentId: student, since: .distantPast)
    try #require(events.count == 2)
    let points = try await repo.fetchHistory(studentId: student, exerciseId: exercise.id)
    model.updateReps(rowIndex: 0, reps: 6)
    try #require(await model.saveAllDayRow(rowIndex: 0))
    await queue.drain()
    #expect(try await repo.prEvents(studentId: student, since: .distantPast) == events)
    #expect(try await repo.fetchHistory(studentId: student, exerciseId: exercise.id) == points)
  }
}

extension FailureRepsTests {
  @Test func wireAndCacheRetainFailureWhenPrescriptionUnavailable() throws {
    let day = try plan().days[0]
    let ordinary = day.exercises[1]
    let json = """
      {"id":"\(UUID())","student_id":"\(student)","plan_exercise_id":"\(ordinary.id)",
       "set_index":0,"reps":1,"completed":true,"logged_at":"2026-12-30T10:00:00Z","to_failure":true}
      """
    let decoder = MeetPRCodec.decoder
    func cached(_ input: String) throws -> StudentSetLog {
      let log = try decoder.decode(SetLogDTO.self, from: Data(input.utf8)).toDomain()
      return try JSONDecoder().decode(StudentSetLog.self, from: JSONEncoder().encode(log))
    }
    let log = try cached(json)
    let old = try cached(json.replacing(",\"to_failure\":true", with: ""))
    #expect(CalendarSet(plan: nil, log: log).reps == nil)
    #expect(CalendarSet(plan: nil, log: old).reps == 1)
    #expect(CalendarSet(plan: ordinary.prescribedSets[0], log: log).reps == 1)
    func csv(_ plans: [StudentPlanExercise]) -> String {
      TrainingLogCSVExporter.csv(logs: [log], names: [:], exercises: plans)
    }
    #expect(csv([]).hasSuffix(",0,,,,true,false,false"))
    #expect(csv([ordinary]).hasSuffix(",0,,1,,true,false,false"))
    let dto = try decoder.decode(FeedbackVideoDTO.self, from: Data(json.utf8))
    let video = try JSONDecoder().decode(
      CoachFeedbackVideo.self, from: JSONEncoder().encode(dto.toDomain()))
    let summary = FeedbackVideoPresentation.summary(video, locale: Locale(identifier: "zh-Hans"))
    #expect(summary.contains("力竭"))
  }
}

extension FailureRepsTests {
  @Test func editorKeepsCapsuleOutsideDisabledTitle() async throws {
    let model = try await workout()
    let draft = try #require(model.currentDrafts?.first)
    let editor = AllDayInlineEditor(
      draft: draft, viewModel: model, keypad: nil, suggestion: nil)
    let title = try editor.inspect().find(
      viewWithAccessibilityIdentifier: "allDay.label.\(draft.id).reps")
    #expect(try title.button().isDisabled())
    #expect(title.findAll(FailureCapsule.self).isEmpty)
    #expect(try editor.inspect().findAll(FailureCapsule.self).count == 1)
  }
}

extension FailureRepsTests {
  @Test func replayKeepsLegacyFailureSingle() async throws {
    let group = try exercise()
    let log = StudentSetLog(
      id: UUID(), studentID: student, planExerciseID: group.id, setIndex: 0,
      loggedAt: .now, weightKg: 100, reps: 1, toFailure: true, completed: true)
    let context = E1RMHistoryReplayContext(
      profile: nil, exerciseByID: [group.exercise.id: group.exercise],
      exerciseIDByPlanExerciseID: [group.id: group.exercise.id],
      oldExerciseIDBySetLogID: [:], existingPointBySetLogID: [:], preservedPoints: [])
    #expect(E1RMCoachRPEReconciler.shouldProducePoint(for: log, context: context))
    let result = try await E1RMHistoryReplayService().rebuild(
      studentID: student, context: context, setLogs: [log], confidencePolicy: .recompute)
    #expect(result.points.map(\.sourceReps) == [1])
    #expect(result.weightBaselines.count == 1)
  }
}

extension FailureRepsTests {
  @Test func failureDemoOpensOnlyUpdateTwo() async {
    let session = UpdateNotesSession(
      studentID: UUID(), repository: nil, defaults: .standard, launch: UpdateLaunch(),
      demo: true, demoSeenUpdate: 1)
    await session.prepare()
    session.consider(eligible: true, bound: true, planPresented: false)
    #expect(session.pages.map(\.demo) == [.failure, .videoLength])
  }
}

extension FailureRepsTests {
  @Test(arguments: ["cancel", "switch", "done", "collapse", "dismiss"])
  func fastReceiptsStillSettleExactlyOnce(exit: String) async throws {
    let plan = try plan()
    let store = TestStudentPlanStore(seed: [student: plan])
    let plans = CountingFailurePlans(store: store)
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) { record in
      if record.draft.id == sets[2].id {
        let completed = StudentPlanView(
          cycleID: plan.cycleID, weekIndex: plan.weekIndex, startDate: plan.startDate,
          days: plan.days.map { $0.replacingCompletion(completedAt: .now, source: "auto") })
        await store.savePublishedProjection(completed, forStudent: student)
      }
      return .planned(record.plannedLog)
    }
    let repo = InMemoryE1RMRepository()
    let model = TodayWorkoutViewModel(
      plans: plans, logs: InMemoryStudentTrainingLogRepository(), e1rm: repo, setSyncQueue: queue)
    await model.load(dayID: plan.days[0].id, studentID: student)
    model.enterTrainingPage()
    let pad = WorkoutKeypadSession()
    try await checkAllButLast(model)
    try tap(2, model, pad)
    try await waitForChange { pad.current != nil }
    pad.update("5")
    await model.allDaySave?.value
    await queue.drain()
    #expect(queue.pendingCount == 0)
    try await waitForChange { !model.isCompletionMutationInFlight }
    #expect(model.currentDay?.completedAt != nil)
    #expect(await plans.calls == 1)
    #expect(model.completionPhase == nil)
    #expect(model.expandedAllDayExerciseID == plan.days[0].exercises[0].id)
    let row = try #require(model.currentDrafts?[2])
    let id = try #require(row.loggedSetID)
    #expect(row.actualReps == 5 && pad.current?.rowID == row.id && pad.previewText == "5")
    #expect(queue.records.last?.plannedLog.id == id && queue.records.last?.plannedLog.reps == 5)
    func counts() async throws -> [Int?] {
      try await repo.fetchHistory(studentId: student, exerciseId: row.exerciseID)
        .filter { $0.setLogId == id }.map(\.sourceReps)
    }
    #expect(try await counts().isEmpty)
    try closeKeypad(pad, exit: exit, model: model)
    try await waitForChange { try await counts() == [5] }
    #expect(model.completionPhase == .celebration && model.expandedAllDayExerciseID == nil)
    #expect(await plans.calls == 1)
    model.completionPhase = nil
    pad.dismiss()
    #expect(model.completionPhase == nil)
  }

  private func closeKeypad(
    _ pad: WorkoutKeypadSession, exit: String, model: TodayWorkoutViewModel
  ) throws {
    let first = try #require(model.currentDrafts?.first)
    switch exit {
    case "cancel": pad.cancel()
    case "switch": pad.openAllDay(draft: first, viewModel: model, field: .weight)
    case "done":
      try WorkoutKeypadOverlay(session: pad).inspect()
        .find(viewWithAccessibilityIdentifier: "numberPad.done").button().tap()
    case "collapse":
      model.toggleAllDayExpansion(first.planExerciseID)
      pad.dismiss()
    default: pad.dismiss()
    }
    pad.cancel()
  }
}

private actor CountingFailurePlans: StudentPlanRepository {
  let base: InMemoryStudentPlanRepository
  private(set) var calls = 0

  init(store: TestStudentPlanStore) { base = InMemoryStudentPlanRepository(store: store) }

  func fetchCurrentPlan(studentID: UUID) async throws -> StudentPlanView? {
    try await base.fetchCurrentPlan(studentID: studentID)
  }

  func fetchCycleDays(studentID: UUID) async throws -> [StudentPlanDay] {
    try await base.fetchCycleDays(studentID: studentID)
  }

  func completeDay(id: UUID, studentID: UUID) async throws -> PlanDayCompletion {
    calls += 1
    return try await base.completeDay(id: id, studentID: studentID)
  }
}

extension FailureRepsTests {
  @Test(arguments: [true, false])
  func switchingDaysLeavesFirstDayComplete(offline: Bool) async throws {
    let original = try plan()
    let first = original.days[0]
    let next = StudentPlanDay(
      id: UUID(), date: first.date.addingTimeInterval(86400), exercises: [try exercise()])
    let plan = StudentPlanView(
      cycleID: original.cycleID, weekIndex: 1, startDate: first.date, days: [first, next])
    let plans = CountingFailurePlans(store: TestStudentPlanStore(seed: [student: plan]))
    let storage = MemorySetSyncStorage()
    let logs = InMemoryStudentTrainingLogRepository()
    let queue = try SetSyncQueue(studentID: student, storage: storage) { _ in
      throw URLError(.notConnectedToInternet)
    }
    let session = StudentSetSyncSession(
      queue: queue, plans: plans, videos: VideoUploadHarness().manager, onLogout: {})
    defer { session.stop() }
    let model = TodayWorkoutViewModel(plans: plans, logs: logs, setSyncQueue: offline ? queue : nil)
    await model.load(dayID: first.id, studentID: student)
    model.enterTrainingPage()
    let pad = WorkoutKeypadSession()
    try await checkAllButLast(model)
    await model.cycleSetResult(id: sets[2].id, keypad: pad)
    try #require(pad.current != nil)
    pad.update("12")
    await model.load(dayID: first.id, studentID: student)
    #expect(pad.previewText == "12" && model.currentDrafts?[2].actualReps == 12)
    #expect(model.completionPhase == nil && model.expandedAllDayExerciseID == first.exercises[0].id)
    await model.load(dayID: next.id, studentID: student)
    pad.dismiss()
    #expect(model.currentDay?.id == next.id)
    #expect(model.completionPhase == nil)
    if offline {
      let restored = try WorkoutCompletionGate(studentID: student, storage: storage)
      #expect(restored.pendingDays == [first.id])
      #expect(queue.records.last?.plannedLog.reps == 12)
      #expect(await plans.calls == 0)
    } else {
      #expect(try await plans.fetchCurrentPlan(studentID: student)?.days.first?.completedAt != nil)
      #expect(await plans.calls == 1)
      let rows = try await logs.fetchLogsForExercise(
        studentID: student, planExerciseID: first.exercises[0].id)
      #expect(rows.filter { $0.setIndex == 2 }.map(\.reps) == [12])
    }
  }

  @Test func addedFailureDoneChecksTheRow() async throws {
    let model = try await workout()
    let pad = WorkoutKeypadSession()
    let clock = SetSyncTestClock()
    model.exerciseAdvanceSleep = { _ in await clock.sleep() }
    for set in sets.prefix(2) { await model.cycleSetResult(id: set.id) }
    await model.cycleSetResult(id: sets[2].id, keypad: pad)
    pad.addAllDaySet(viewModel: model)
    let extra = try #require(model.currentDrafts?.last)
    try #require(extra.isExtra)
    pad.openAllDay(draft: extra, viewModel: model, field: .reps)
    pad.update("12")
    try WorkoutKeypadOverlay(session: pad).inspect()
      .find(viewWithAccessibilityIdentifier: "numberPad.done").button().tap()
    try await waitForChange { model.currentDrafts?.last?.completed == true }
    #expect(model.currentDrafts?.last?.actualReps == 12)
    try await waitForChange { pad.current == nil }
    try #require(model.finishingExerciseID == extra.planExerciseID)
    await clock.waitUntilSleeping()
    clock.advance()
    try await waitForChange { model.expandedAllDayExerciseID == model.allDaySheet.last?.id }
  }

  @Test func convertedStudentRowHasNoCircle() async throws {
    let model = try await workout()
    var draft = try #require(model.currentDrafts?.first)
    draft.useAddedSlot(0, dayID: try #require(model.currentDay?.id))
    let row = AllDaySetRow(draft: draft, viewModel: model, editable: true, onVideo: {})
    let inspected = try row.inspect()
    _ = try inspected.find(viewWithAccessibilityIdentifier: "todayWorkout.set.\(draft.id).number")
    let circles = inspected.findAll(ViewType.Button.self).filter {
      (try? $0.accessibilityIdentifier()) == "allDay.result.\(draft.id)"
    }
    #expect(circles.isEmpty)
  }
}

extension FailureRepsTests {
  @Test func clearingResultAfterTypingLeavesTheDayComplete() async throws {
    let logs = InMemoryStudentTrainingLogRepository()
    let model = try await workout(logs: logs)
    let pad = WorkoutKeypadSession()
    try await checkAllButLast(model)
    let id = sets[2].id
    await model.cycleSetResult(id: id, keypad: pad)
    let settled = try #require(model.currentDay?.completedAt)
    pad.update("12")
    await model.cycleSetResult(id: id, keypad: pad)
    #expect(pad.current != nil && model.currentDrafts?[2].failed == true)
    await model.cycleSetResult(id: id, keypad: pad)
    try #require(await model.saveAllDayRow(rowIndex: 1))
    #expect(pad.current == nil && model.currentDay?.completedAt == settled)
    let exercise = try #require(model.currentDrafts?[2].planExerciseID)
    let rows = try await logs.fetchLogsForExercise(studentID: student, planExerciseID: exercise)
    let saved = try #require(rows.first { $0.setIndex == 2 })
    #expect(!saved.completed && !saved.failed && saved.reps == 12)
  }
}

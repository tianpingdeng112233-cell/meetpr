import CoreModels
import Foundation
import Networking
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

extension PublishedDayTrainingTests {
  @Test func finishLaterRecoveryWaitsForConfirmedLogs() async throws {
    let student = StudentDemoSeed.studentID
    let plan = StudentAddedTestPlan.unsettledDemo()
    let day = plan.days[0]
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let logs = SettledDayLogs()
    logs.authoritative = false
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) {
      .planned($0.plannedLog)
    }
    let harness = VideoUploadHarness()
    let session = StudentSetSyncSession(
      queue: queue, plans: plans, videos: harness.manager, onLogout: {})
    defer { session.stop() }
    queue.videoCompletion?.recoveryLogs = logs
    let rows = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
    try queue.completionGate.request(dayID: day.id, finishLater: true)
    try queue.completionGate.waitForVideos(
      dayID: day.id, trainingDate: day.date, startedAt: .now,
      scope: WorkoutVideoScope(drafts: rows))
    await queue.videoCompletion?.refresh()
    #expect(queue.completionGate.pendingDays == [day.id])
    _ = try await logs.recordSet(
      TodayWorkoutViewModel.makeLog(
        from: rows[0], studentID: student, completed: true, failed: false, loggedAt: day.date))
    await queue.videoCompletion?.refresh()
    #expect(queue.completionGate.pendingDays == [day.id])
    #expect(try await plans.fetchDay(studentID: student, dayID: day.id)?.completedAt == nil)
    logs.authoritative = true
    await queue.videoCompletion?.refresh()
    #expect(queue.completionGate.pendingDays.isEmpty)
    #expect(try await plans.fetchDay(studentID: student, dayID: day.id)?.completedAt != nil)
  }

  @Test func finishLaterPlanOnlyFillsAreReadOnlyUntilRealLogsArrive() async throws {
    let student = StudentDemoSeed.studentID
    let plan = try await cachedFillPlan(student: student)
    let day = plan.days[0]
    let now = try #require(day.completedAt)
    let logs = SettledDayLogs()
    logs.authoritative = false
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: logs, now: { now })
    await model.load(dayID: day.id, studentID: student)
    let rows = try #require(model.currentDrafts)
    #expect(!model.canWriteRow(rows[0]))
    #expect(model.canWriteRow(rows[4]))
    _ = try await logs.recordSet(
      TodayWorkoutViewModel.makeLog(
        from: rows[0], studentID: student, completed: true, failed: true, loggedAt: now))
    logs.authoritative = true
    await model.refreshCurrentPlan(dayID: day.id, studentID: student)
    let result = try #require(model.currentDrafts?.first)
    #expect(result.failed && result.filledBy == nil)
    #expect(model.canWriteRow(result))
  }

  private func cachedFillPlan(student: UUID) async throws -> StudentPlanView {
    let fixture = intensityProjectionFixture()
    let tree = fixture.tree
    let completed = PlanDay(
      id: tree.days[0].id, planID: tree.plan.id, dayOfWeek: 1, weekNumber: 1, sortOrder: 0,
      completedAt: tree.plan.startDate, completionSource: "silent")
    let sets = try (1...5).map { number in
      let source = number == 5 ? "null" : (number == 2 ? "\"hold\"" : "\"silent\"")
      let data = Data(
        """
        {"id":"\(UUID())","plan_exercise_id":"\(tree.exercises[0].id)",
         "set_number":\(number),"target_reps":5,"intensity_mode":"weight","target_value":"80",
         "set_type":"working","filled_by":\(source),"created_at":"2026-08-12T12:00:00Z"}
        """.utf8)
      return try MeetPRCodec.decoder.decode(PlanSetDTO.self, from: data).toDomain()
    }
    let plan = StudentPlanProjection.project(
      tree: TrainingPlanTree(
        plan: tree.plan, days: [completed], exercises: tree.exercises, sets: sets),
      catalog: [fixture.catalogExercise], weekIndex: 1)
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    try await StudentPlanCache(directory: directory).save(plan: plan, studentID: student)
    let restored = await StudentPlanCache(directory: directory).loadPlan(studentID: student)
    return try #require(restored)
  }

  @Test func finishLaterOfflineRestartRespectsPlanFillsAndRealResults() async throws {
    let student = StudentDemoSeed.studentID
    let plan = try await cachedFillPlan(student: student)
    let day = plan.days[0]
    let logs = SettledDayLogs()
    logs.authoritative = false
    var rows = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
    rows[1].actualReps = 6
    rows[1].actualRPE = 7
    for index in 0...3 {
      rows[index].actualWeight = 95
      _ = try await logs.recordSet(
        TodayWorkoutViewModel.makeLog(
          from: rows[index], studentID: student, completed: index == 3, failed: index == 2,
          loggedAt: day.date))
    }
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) {
      .planned($0.plannedLog)
    }
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: logs, setSyncQueue: queue)
    #expect(model.openSetCount(for: day) == 1)
    await model.load(dayID: day.id, studentID: student)
    let drafts = try #require(model.currentDrafts)
    #expect(drafts.map(\.filledBy) == ["silent", "hold", nil, nil, nil])
    #expect(drafts[0].completed && drafts[0].assumed && drafts[0].actualWeight == 80)
    // "Mark all done" stored what the student had typed, so the stale row still has the numbers.
    #expect(drafts[1].completed && drafts[1].assumed && drafts[1].actualWeight == 95)
    #expect(drafts[1].actualReps == 6 && drafts[1].actualRPE == 7)
    #expect(drafts[2].failed && drafts[3].completed && drafts[3].actualWeight == 95)
    #expect(model.openSetCount(for: day) == 1)
    #expect(!model.canWriteRow(drafts[0]) && !model.canWriteRow(drafts[1]))
    #expect(await model.commitSet(rowIndex: 0) == false)
    #expect(await model.commitSet(rowIndex: 4))
    #expect(queue.pendingCount(dayID: day.id) == 1)
    #expect(model.openSetCount(for: day) == 0)
    #expect(model.allDaySheet.first?.node == .completed)
  }
}

@MainActor
@Suite struct PublishedDayTrainingTests {
  @Test(arguments: [false, true])
  func finishLaterConfirmedResultsReplaceStaleRowsOnTheVisibleDay(external: Bool) async throws {
    let student = StudentDemoSeed.studentID
    let demo = FinishLaterDemo.silent.plan(from: StudentDemoSeed.makePlanView())
    let prior = demo.days[1]
    let silent = prior.replacingCompletion(completedAt: prior.date, source: "silent")
    let store = TestStudentPlanStore(seed: [student: demo])
    let logs = SettledDayLogs()
    let plans = InMemoryStudentPlanRepository(store: store)
    let model = TodayWorkoutViewModel(plans: plans, logs: logs)
    await model.load(dayID: prior.id, studentID: student)
    let server = StudentPlanView(
      cycleID: demo.cycleID, weekIndex: 4, startDate: demo.startDate,
      days: demo.days.map { $0.id == prior.id ? silent : $0 })
    await store.savePublishedProjection(server, forStudent: student)
    logs.authoritative = false
    if external { model.applyPlanProjection(server) }
    await model.refreshCurrentPlan(dayID: prior.id, studentID: student)
    #expect(model.openSetCount(for: silent) == 0)
    let row = try #require(model.currentDrafts?.first)
    let writable = model.canWriteRow(row)
    #expect(!writable)
    _ = try await logs.recordSet(
      TodayWorkoutViewModel.makeLog(
        from: row, studentID: student, completed: true, failed: false, loggedAt: prior.date))
    logs.authoritative = true
    await model.refreshCurrentPlan(dayID: prior.id, studentID: student)
    #expect(model.currentDrafts?.first?.completed == true)
    #expect(model.openSetCount(for: silent) == 13)
    #expect(!model.canWriteRow(row))
  }

  @Test(arguments: [false, true])
  func finishLaterRequiresThisPlansResultsAfterRefreshOrHandoff(handoff: Bool) async throws {
    let student = StudentDemoSeed.studentID
    let fixture = HandoffWorkoutFixture()
    var demo = FinishLaterDemo.silent.plan(from: fixture.current)
    demo.handoff = fixture.current.handoff
    let prior = demo.days[1]
    let silent = prior.replacingCompletion(completedAt: prior.date, source: "silent")
    let repository = HandoffWorkoutRepository(current: demo, upcoming: fixture.upcoming)
    let logs = SettledDayLogs()
    let model = TodayWorkoutViewModel(plans: repository, logs: logs)
    await model.load(dayID: demo.days[2].id, studentID: student)
    await repository.publishSilentDay(silent)
    logs.authoritative = false
    if handoff {
      #expect(await model.commitSet(rowIndex: 0))
      await model.browseAdjacentPlan(forward: true)
      #expect(model.displayedPlan?.cycleID == fixture.upcoming.cycleID)
      await model.returnToCurrentPlan()
    } else {
      await model.refreshCurrentPlan(dayID: demo.days[2].id, studentID: student)
    }
    #expect(model.displayedPlan?.cycleID == demo.cycleID)
    #expect(model.planDays[1].completionSource == "silent")
    #expect(model.openSetCount(for: silent) == 0)
    let row = try #require(TodayWorkoutViewModel.makeDrafts(for: prior, existingLogs: []).first)
    let writable = model.canWrite(silent, row: row)
    #expect(!writable)
    logs.authoritative = true
    await model.load(dayID: prior.id, studentID: student)
    #expect(model.openSetCount(for: silent) == 14)
    #expect(model.canWriteRow(row))
  }

  @Test(arguments: [false, true])
  func finishLaterWaitsForConfirmedSilentResults(filled: Bool) async throws {
    let student = StudentDemoSeed.studentID
    let demo = FinishLaterDemo.silent.plan(from: StudentDemoSeed.makePlanView())
    let prior = demo.days[1]
    let silent = prior.replacingCompletion(completedAt: prior.date, source: "silent")
    let store = TestStudentPlanStore(seed: [student: demo])
    let logs = SettledDayLogs()
    for log in FinishLaterDemo.silent.logs(in: demo, studentID: student) {
      _ = try await logs.recordSet(log)
    }
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: store), logs: logs)
    await model.load(dayID: demo.days[2].id, studentID: student)
    let server = StudentPlanView(
      cycleID: demo.cycleID, weekIndex: 4, startDate: demo.startDate,
      days: demo.days.map { $0.id == prior.id ? silent : $0 })
    await store.savePublishedProjection(server, forStudent: student)
    logs.authoritative = false
    #expect(await model.commitSet(rowIndex: 0))
    #expect(model.planDays[1].completionSource == "silent")
    #expect(model.openSetCount(for: silent) == 0)
    await model.load(dayID: prior.id, studentID: student)
    #expect(model.openSetCount(for: silent) == 0)
    #expect(model.currentDay?.id == demo.days[2].id)
    let rows = TodayWorkoutViewModel.makeDrafts(for: prior, existingLogs: [])
    #expect(!model.canWrite(silent, row: rows[7]))
    if filled {
      for row in rows.dropFirst(7) {
        _ = try await logs.recordSet(
          TodayWorkoutViewModel.makeLog(
            from: row, studentID: student, completed: true, failed: false, loggedAt: prior.date))
      }
    }
    logs.authoritative = true
    await model.load(dayID: prior.id, studentID: student)
    #expect(model.currentDay?.id == prior.id)
    #expect(model.openSetCount(for: silent) == (filled ? 0 : 7))
    #expect(model.canWriteRow(rows[7]) == !filled)
  }

  @Test func reopeningAlwaysSelectsCursorDespiteRecentWorkInAnotherWeek() async throws {
    let plan = StudentAddedTestPlan.unsettledDemo()
    let student = StudentDemoSeed.studentID
    let cursor = try #require(StudentPlanSequence(days: plan.days).cursorDay)
    let day = try #require(plan.days.first { $0.weekNumber == cursor.weekNumber + 1 })
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let logs = InMemoryStudentTrainingLogRepository()
    let model = TodayWorkoutViewModel(plans: plans, logs: logs)
    await model.load(dayID: day.id, studentID: student)
    #expect(await model.commitSet(rowIndex: 0))

    let reopened = TodayWorkoutViewModel(plans: plans, logs: logs)
    await reopened.load(dayID: nil, studentID: student)
    #expect(reopened.currentDay?.id == cursor.id)
    await reopened.load(dayID: day.id, studentID: student)
    #expect(reopened.currentDrafts?.first?.completed == true)
  }

  @Test(arguments: [-14, 0, 14])
  func anyWeekCanRecordAndCompleteWithoutAdvancingPastUnsettledWeek(daysFromSelected: Int)
    async throws
  {
    let plan = StudentAddedTestPlan.unsettledDemo()
    let student = StudentDemoSeed.studentID
    let cursor = try #require(StudentPlanSequence(days: plan.days).cursorDay)
    let day = try #require(plan.days.first { $0.weekNumber == cursor.weekNumber + 1 })
    let exercise = try #require(day.exercises.first)
    let now = day.date.addingTimeInterval(Double(daysFromSelected) * 86400)
    let plans = InMemoryStudentPlanRepository(
      store: TestStudentPlanStore(seed: [student: plan]), now: { now })
    let logs = InMemoryStudentTrainingLogRepository()
    let model = TodayWorkoutViewModel(plans: plans, logs: logs, now: { now })
    await model.load(dayID: day.id, studentID: student)

    // Camera attachment allocation, editing and the exercise check all use this selected day.
    #expect(await model.ensureLoggedSetID(rowIndex: 0) != nil)
    model.updateWeight(rowIndex: 0, weight: 102.5)
    #expect(await model.saveAllDayRow(rowIndex: 0))
    #expect(await model.toggleAllDayExercise(exercise.id))
    model.addExtraSet(exerciseID: exercise.id)
    #expect(model.currentDrafts?.contains(where: \.isExtra) == true)
    let added = Exercise(
      id: UUID(), name: "Added", exerciseType: .accessory, isCompetitionLift: false,
      muscleGroups: [], equipment: [], createdAt: now)
    model.addStudentExercise(added)
    #expect(
      model.currentDrafts?.contains { $0.isStudentAdded && $0.exerciseID == added.id } == true)
    #expect(model.currentDay?.completedAt != nil)

    let saved = try #require(try await plans.fetchCurrentPlan(studentID: student))
    #expect(saved.days.first { $0.id == day.id }?.completedAt != nil)
    #expect(saved.days.first { $0.id == cursor.id }?.completedAt == nil)
    #expect(StudentPlanSequence(days: saved.days).cursorDay?.id == cursor.id)
    #expect(model.completionPhase == .celebration)
    let recorded = try await logs.fetchLogsForExercise(
      studentID: student, planExerciseID: exercise.id)
    #expect(recorded.first { $0.setIndex == 0 }?.weightKg == 102.5)

    let reopened = TodayWorkoutViewModel(plans: plans, logs: logs)
    await reopened.load(dayID: nil, studentID: student)
    #expect(reopened.currentDay?.id == cursor.id)
  }

  @Test(arguments: [false, true])
  func selectedDayControlsFollowSettlementRatherThanWeek(completed: Bool) async throws {
    let base = StudentAddedTestPlan.unsettledDemo()
    let cursor = try #require(StudentPlanSequence(days: base.days).cursorDay)
    let selected = try #require(base.days.first { $0.weekNumber > cursor.weekNumber })
    let day = selected.replacingCompletion(
      completedAt: completed ? Date().addingTimeInterval(-86_400) : nil, source: "manual")
    let plan = StudentPlanView(
      cycleID: base.cycleID, weekIndex: base.weekIndex, startDate: base.startDate,
      days: base.days.map { $0.id == day.id ? day : $0 })
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(
        store: TestStudentPlanStore(seed: [StudentDemoSeed.studentID: plan])),
      logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: day.id, studentID: StudentDemoSeed.studentID)
    let drafts = try #require(model.currentDrafts)
    let first = try #require(drafts.first)
    let presentation = TodayWorkoutPresentation(
      day: day, drafts: drafts, references: [:], started: false)
    let editable = FlexibleTrainingDay.canWrite(day, in: model.planDays)
    var captured: UUID?
    var noted: UUID?
    let sheet = AllDaySheetView(
      presentation: presentation, viewModel: model, editable: editable, today: Date(),
      onVideo: { captured = $0.draft.id }, onNote: { noted = $0.planExerciseID })
    model.toggleAllDayExpansion(first.planExerciseID)
    let view = try sheet.inspect()
    #expect(presentation.completionAvailability(isEditable: editable).sticky == !completed)
    #expect(try !view.find(viewWithAccessibilityIdentifier: "allDay.row.\(first.id)").isDisabled())
    for identifier in ["allDay.camera.\(first.id)", "allDay.complete.\(first.planExerciseID)"] {
      _ = try view.find(viewWithAccessibilityIdentifier: identifier)
    }
    for identifier in [
      "allDay.note.\(first.planExerciseID)", "studentAdded.addExercise",
    ] {
      #expect(view.findAll { try $0.accessibilityIdentifier() == identifier }.isEmpty == completed)
    }
    if !completed {
      try view.find(viewWithAccessibilityIdentifier: "allDay.camera.\(first.id)").button().tap()
      try view.find(viewWithAccessibilityIdentifier: "allDay.note.\(first.planExerciseID)").button()
        .tap()
      #expect(captured == first.id)
      #expect(noted == first.planExerciseID)
    } else {
      #expect(await model.ensureLoggedSetID(rowIndex: 0) != nil)
      #expect(await model.toggleAllDayExercise(first.planExerciseID))
      #expect(await model.toggleAllDayExercise(first.planExerciseID))
      #expect(await model.completeCurrentDay() == false)
      model.addExtraSet(exerciseID: first.planExerciseID)
      #expect(model.currentDrafts?.count == drafts.count)
    }
  }

}

extension HandoffWorkoutRepository {
  fileprivate func publishSilentDay(_ silent: StudentPlanDay) {
    current = StudentPlanView(
      cycleID: current.cycleID, handoff: current.handoff, weekIndex: current.weekIndex,
      startDate: current.startDate, days: current.days.map { $0.id == silent.id ? silent : $0 })
  }
}

@MainActor private final class SettledDayLogs: StudentAddedLogRepository {
  var authoritative = true
  private let base = InMemoryStudentTrainingLogRepository()

  func fetchAllLogs(studentID: UUID, in range: ClosedRange<Date>) async throws -> StudentWorkoutLogs
  {
    let logs = try await base.fetchLogs(studentID: studentID, in: range)
    return StudentWorkoutLogs(planned: logs, added: [], isAuthoritative: authoritative)
  }
  func fetchLogs(studentID: UUID, in range: ClosedRange<Date>) async throws -> [StudentSetLog] {
    try await base.fetchLogs(studentID: studentID, in: range)
  }
  func fetchLogsForExercise(studentID: UUID, planExerciseID: UUID) async throws -> [StudentSetLog] {
    try await base.fetchLogsForExercise(studentID: studentID, planExerciseID: planExerciseID)
  }
  func recordSet(_ log: StudentSetLog) async throws -> StudentSetLog {
    try await base.recordSet(log)
  }
  func recordAddedSet(_ log: StudentAddedSetLog) async throws -> StudentAddedSetLog {
    try await base.recordAddedSet(log)
  }
  func deleteAddedSet(id: UUID, studentID: UUID, videoID: UUID?) async throws {
    try await base.deleteAddedSet(id: id, studentID: studentID, videoID: videoID)
  }
}

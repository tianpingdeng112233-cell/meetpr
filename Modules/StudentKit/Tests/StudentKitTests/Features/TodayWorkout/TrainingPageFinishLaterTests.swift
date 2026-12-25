import CoreModels
import Foundation
import RepositoryContracts
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

extension TrainingPageTests {
  @Test(arguments: [false, true])
  func finishLaterReopensOnlyMissingSetsAndDatesTheResult(queued: Bool) async throws {
    let calendar = PlanCalendarDayIdentity.utcCalendar
    let now = try Date("2026-12-25T12:00:00Z", strategy: .iso8601)
    let old = now.addingTimeInterval(-86400 * 10)
    let day = plan.days[3].replacingCompletion(completedAt: old, source: "manual")
    let finished = StudentPlanView(cycleID: plan.cycleID, weekIndex: 1, startDate: old, days: [day])
    let repo = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: finished]))
    let rows = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
    let logs = InMemoryStudentTrainingLogRepository(
      seed: rows.enumerated().map { index, row in
        TodayWorkoutViewModel.makeLog(
          from: row, studentID: student, completed: index != 1,
          failed: false, loggedAt: old, loggedDate: "2026-12-15")
      })
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) {
      .planned(try await logs.recordSet($0.plannedLog))
    }
    if queued {
      try queue.enqueue(
        dayID: day.id, trainingDate: day.scheduledDate, draft: rows[1],
        recordedAt: old, loggedDate: "2026-12-15")
    }
    let model = TodayWorkoutViewModel(
      plans: repo, logs: logs,
      setSyncQueue: queued ? queue : nil, calendar: calendar, now: { now })
    await model.load(dayID: day.id, studentID: student)
    model.enterTrainingPage()
    #expect(model.expandedAllDayExerciseID == rows[1].planExerciseID)
    #expect(model.openSetCount(for: day) == 1)
    #expect(await model.ensureLoggedSetID(rowIndex: 0) == nil)
    #expect(!(await model.commitSet(rowIndex: 0, failed: true)))
    #expect(model.addWarmupSet(exerciseID: rows[1].planExerciseID) == nil)
    model.updateWeight(rowIndex: 1, weight: 75)
    #expect(await model.toggleAllDayExercise(rows[1].planExerciseID))
    #expect(model.openSetCount(for: day) == 0)
    #expect(model.finishedOpenSetsDayID == day.id)
    #expect(model.currentDay?.completedAt == old)
    #expect(model.completionPhase == nil)
    #expect(model.currentDrafts?[1].loggedDate == "2026-12-25")
    // The check on a finished exercise only folds or unfolds it.
    #expect(await model.toggleAllDayExercise(rows[1].planExerciseID))
    #expect(model.expandedAllDayExerciseID == rows[1].planExerciseID)
    #expect(model.openSetCount(for: day) == 0)
    if queued { #expect(queue.records.last?.loggedDate == "2026-12-25") }
    let restored = TodayWorkoutViewModel(
      plans: repo, logs: logs,
      setSyncQueue: queued ? queue : nil, calendar: calendar, now: { now })
    await restored.load(dayID: day.id, studentID: student)
    await restored.cycleSetResult(id: rows[1].id)
    #expect(restored.currentDrafts?[1].failed == true)
    await restored.cycleSetResult(id: rows[1].id)
    #expect(restored.openSetCount(for: day) == 1)
  }
}

extension TrainingPageTests {
  @Test(arguments: [false, true])
  func finishLaterCatchUpMovesToTheNextOpenExercise(bySet: Bool) async throws {
    let old = Date.now.addingTimeInterval(-86_400 * 10)
    let day = plan.days[3].replacingCompletion(completedAt: old, source: "manual")
    let finished = StudentPlanView(cycleID: plan.cycleID, weekIndex: 1, startDate: old, days: [day])
    let rows = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
    let first = try #require(rows.first?.planExerciseID)
    let last = try #require(rows.last)
    #expect(first != last.planExerciseID)
    // Only the first exercise and the very last set are still open.
    let logs = InMemoryStudentTrainingLogRepository(
      seed: rows.filter { $0.planExerciseID != first && $0.id != last.id }.map {
        TodayWorkoutViewModel.makeLog(
          from: $0, studentID: student, completed: true, failed: false, loggedAt: old)
      })
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: finished])),
      logs: logs)
    model.exerciseAdvanceSleep = { _ in }
    await model.load(dayID: day.id, studentID: student)
    model.enterTrainingPage()
    #expect(model.expandedAllDayExerciseID == first)
    model.toggleAllDayExpansion(last.planExerciseID)
    if bySet {
      #expect(await model.commitSet(rowIndex: rows.count - 1))
    } else {
      #expect(await model.toggleAllDayExercise(last.planExerciseID))
    }
    try await waitUntilOnMain { model.expandedAllDayExerciseID == first }
    #expect(model.exerciseScrollTarget == first)
    #expect(model.completionPhase == nil)
  }

  @Test func finishLaterDialogAndRewardUsePrescriptionProgress() async throws {
    let demo = TrainingFlowDemoScenario.trainingPage(StudentDemoSeed.makePlanView())
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: demo])),
      logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: demo.days[3].id, studentID: student)
    await model.requestFinish()
    let zero = FinishConfirmation(model: model, progress: try #require(model.finishConfirmation))
    let later = studentCopy("以后补", traditional: "以後補", english: "Do later")
    _ = try zero.inspect().find(text: StudentStrings.replacing(.finishAll, values: ["14"]))
    #expect((try? zero.inspect().find(text: later)) == nil)
    model.cancelFinish()
    for group in model.allDaySheet.prefix(2) {
      #expect(await model.toggleAllDayExercise(group.id))
    }
    await model.requestFinish()
    let partial = FinishConfirmation(model: model, progress: try #require(model.finishConfirmation))
    let old = studentCopy(
      "要把剩下的组全部标为已完成吗？", traditional: "要把剩下的組全部標為已完成嗎？",
      english: "Mark the remaining sets as done?")
    #expect((try? partial.inspect().find(text: old)) == nil)
    _ = try partial.inspect().find(text: later)
    await model.confirmFinish(skipReminder: false, later: true)
    let day = try #require(model.currentDay)
    let rows = try #require(model.currentDrafts)
    let reward = WorkoutCompletionPresentation(
      day: day, drafts: rows, references: [:],
      weekCode: "W4D2", coachName: nil, locale: Locale(identifier: "zh-Hans"))
    #expect(reward.completedSuccessfulSets == 7 && reward.totalPlannedSets == 14)
    #expect(reward.setCompletionLabel == "7 组以后补")
    #expect(model.openSetCount(for: day) == 7)
    #expect(model.allDaySheet[2].node == .current)
    #expect(
      model.openSetCount(for: day.replacingCompletion(completedAt: .now, source: "backfill")) == 0)
  }
}

extension TrainingPageTests {
  @Test func finishLaterDemoShowsAllFourStartingStates() async throws {
    for scenario in ["now", "later", "silent", "zero"] {
      let scene = try #require(FinishLaterDemo(rawValue: scenario))
      let demo = scene.plan(from: StudentDemoSeed.makePlanView())
      let logs = scene.logs(in: demo, studentID: student)
      let model = TodayWorkoutViewModel(
        plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: demo])),
        logs: InMemoryStudentTrainingLogRepository(seed: logs))
      await model.load(dayID: nil, studentID: student)
      let day = demo.days[1]
      #expect(day.exercises.map { $0.prescribedSets.count } == [4, 3, 4, 3])
      #expect(
        model.currentDay?.id == demo.days[scenario == "later" ? 3 : scenario == "silent" ? 2 : 1].id
      )
      #expect(model.openSetCount(for: day) == (scenario == "later" ? 7 : 0))
      await model.load(dayID: day.id, studentID: student)
      let progress = TrainingSetProgress(model.currentDrafts ?? [])
      #expect(progress.done == (scenario == "zero" ? 0 : 7))
      #expect(progress.total == 14)
      if scenario == "later" {
        let banner = DayCompletionBanner(
          totalSets: 14, progress: progress, isPast: true,
          showsUndo: false, isUndoDisabled: false, onShowReview: {}, onUndo: {})
        #expect(
          banner.title
            == studentCopy(
              "已完成 7/14 组", traditional: "已完成 7/14 組",
              english: "7/14 sets done"))
        #expect(!FlexibleTrainingDay.canUndo(day.id, days: demo.days, now: Date()))
      }
    }
  }
}

extension TrainingPageTests {
  @Test(arguments: [false, true])
  func finishLaterQueuedMakeupKeepsDefaultDayAfterRelaunch(sameDay: Bool) async throws {
    let demo = FinishLaterDemo.later.plan(from: StudentDemoSeed.makePlanView())
    let logs = InMemoryStudentTrainingLogRepository(
      seed: FinishLaterDemo.later.logs(in: demo, studentID: student))
    let repo = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: demo]))
    let storage = MemorySetSyncStorage()
    func offlineQueue() throws -> SetSyncQueue {
      try SetSyncQueue(studentID: student, storage: storage) { _ in
        throw URLError(.notConnectedToInternet)
      }
    }
    let time = sameDay ? try #require(demo.days[1].completedAt) : Date()
    let model = TodayWorkoutViewModel(
      plans: repo, logs: logs, setSyncQueue: try offlineQueue(), now: { time })
    await model.load(dayID: demo.days[1].id, studentID: student)
    #expect(await model.commitSet(rowIndex: 7))
    await model.enterTraining()
    #expect(model.currentDay?.id == demo.days[3].id)
    let restored = TodayWorkoutViewModel(plans: repo, logs: logs, setSyncQueue: try offlineQueue())
    await restored.load(dayID: nil, studentID: student)
    #expect(restored.currentDay?.id == demo.days[3].id)
    #expect(restored.openSetCount(for: demo.days[1]) == 6)
  }
}

extension TrainingPageTests {
  @Test func finishLaterUsesGregorianTrainingDate() throws {
    var calendar = Calendar(identifier: .buddhist)
    calendar.timeZone = PlanCalendarDayIdentity.utcCalendar.timeZone
    let then = try Date("2026-12-26T03:59:59Z", strategy: .iso8601)
    #expect(TodayWorkoutViewModel.gymDate(then, calendar: calendar) == "2026-12-25")
  }

  @Test func finishLaterKeypadExcludesLockedRows() async throws {
    let demo = FinishLaterDemo.later.plan(from: StudentDemoSeed.makePlanView())
    let day = demo.days[1]
    let rows = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
    let first = TodayWorkoutViewModel.makeLog(
      from: rows[0], studentID: student, completed: true, failed: false, loggedAt: day.date,
      loggedDate: "2000-01-01")
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: demo])),
      logs: InMemoryStudentTrainingLogRepository(seed: [first]))
    await model.load(dayID: day.id, studentID: student)
    let pad = WorkoutKeypadSession()
    pad.openAllDay(draft: rows[1], viewModel: model, field: .weight)
    pad.update("130")
    pad.fillAllDay(.upward, viewModel: model)
    #expect(pad.actionMessage == StudentStrings.localized(.keypadNoRowsUp))
    #expect(model.currentDrafts?[0].actualWeight == first.weightKg)
    pad.dismiss()
  }

  @Test(arguments: [false, true])
  func finishLaterSilentUsesServerResults(filled: Bool) async throws {
    let demo = FinishLaterDemo.silent.plan(from: StudentDemoSeed.makePlanView())
    let store = TestStudentPlanStore(seed: [student: demo])
    let plans = InMemoryStudentPlanRepository(store: store)
    let logs = InMemoryStudentTrainingLogRepository(
      seed: FinishLaterDemo.silent.logs(in: demo, studentID: student))
    let model = TodayWorkoutViewModel(plans: plans, logs: logs)
    await model.load(dayID: demo.days[2].id, studentID: student)
    let prior = demo.days[1]
    let silent = prior.replacingCompletion(completedAt: Date(), source: "silent")
    let server = StudentPlanView(
      cycleID: demo.cycleID, weekIndex: 4, startDate: demo.startDate,
      days: demo.days.map { $0.id == prior.id ? silent : $0 })
    await store.savePublishedProjection(server, forStudent: student)
    if filled {
      for row in TodayWorkoutViewModel.makeDrafts(for: prior, existingLogs: []).dropFirst(7) {
        try await logs.recordSet(
          TodayWorkoutViewModel.makeLog(
            from: row, studentID: student, completed: true, failed: false, loggedAt: prior.date))
      }
    }
    #expect(await model.commitSet(rowIndex: 0))
    let previous = try #require(model.planDays.first(where: { $0.id == prior.id }))
    #expect(previous.completionSource == "silent")
    #expect(model.openSetCount(for: previous) == (filled ? 0 : 7))
    #expect(model.currentDay?.id == demo.days[2].id)
  }

  @Test func finishLaterRetryAfterLastSetKeepsTheOriginalIntent() async throws {
    let day = plan.days[0]
    let logs = InMemoryStudentTrainingLogRepository()
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) {
      .planned(try await logs.recordSet($0.plannedLog))
    }
    queue.start()
    defer { queue.stop() }
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: logs, setSyncQueue: queue)
    await model.load(dayID: day.id, studentID: student)
    // A non-definitive server error leaves this intent in the gate.
    try queue.completionGate.request(dayID: day.id, finishLater: true)
    for index in (model.currentDrafts ?? []).indices {
      #expect(await model.commitSet(rowIndex: index))
    }
    #expect(model.currentDay?.completedAt != nil)
    #expect(queue.completionGate.pendingDays.isEmpty)
  }

  @Test func finishLaterOldIntentRetainsAutomaticMeaning() throws {
    let storage = MemorySetSyncStorage()
    let day = plan.days[0]
    let bytes = Data(#"[{"dayID":"\#(day.id)"}]"#.utf8)
    storage.write(bytes, account: student, name: "completion")
    let gate = try WorkoutCompletionGate(studentID: student, storage: storage)
    #expect(gate.pendingDays == [day.id])
    #expect(!gate.finishesLater(dayID: day.id))
    try gate.request(dayID: day.id)
    #expect(gate.fill(dayID: day.id) == nil)
  }
}

extension TrainingPageTests {
  @Test func finishLaterCanReturnToACompletedPreviousPlan() async throws {
    let fixture = HandoffWorkoutFixture()
    let scene = FinishLaterDemo.later
    let demo = scene.plan(from: fixture.current)
    let finished = StudentPlanView(
      cycleID: demo.cycleID, handoff: fixture.current.handoff, weekIndex: 4,
      startDate: demo.startDate,
      days: Array(demo.days.prefix(3)))
    let repository = HandoffWorkoutRepository(current: finished, upcoming: fixture.upcoming)
    await repository.advance()
    let model = TodayWorkoutViewModel(
      plans: repository,
      logs: InMemoryStudentTrainingLogRepository(seed: scene.logs(in: finished, studentID: student))
    )
    await model.load(dayID: nil, studentID: student)
    let initialID = model.currentDay?.id
    await model.browseAdjacentPlan(forward: false)
    #expect(model.browsingPastPlan)
    #expect(model.trainingEmptyState == nil)
    await model.loadBrowsingDay(finished.days[1].id)
    #expect(model.openSetCount(for: finished.days[1]) == 7)
    #expect(await model.commitSet(rowIndex: 7))
    #expect(model.openSetCount(for: finished.days[1]) == 6)
    await model.returnToCurrentPlan()
    #expect(model.currentDay?.id == initialID)
    #expect(await repository.completions == 0)
  }
}

extension TrainingPageTests {
  @Test func finishLaterCancellingOnlyResultAfterErrorAsksAgain() async throws {
    let day = plan.days[0]
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) {
      .planned($0.plannedLog)
    }
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: InMemoryStudentTrainingLogRepository(), setSyncQueue: queue)
    await model.load(dayID: day.id, studentID: student)
    let row = try #require(model.currentDrafts?.first)
    #expect(await model.commitSet(rowIndex: 0))
    try queue.completionGate.request(dayID: day.id, finishLater: true)
    await model.cycleSetResult(id: row.id)
    await model.cycleSetResult(id: row.id)
    await queue.drain()
    await model.requestFinish()
    #expect(model.finishConfirmation?.done == 0)
    #expect(!queue.completionGate.finishesLater(dayID: day.id))
    #expect(model.currentDay?.completedAt == nil)
  }

  @Test func finishLaterLateReceiptUsesTrainingTimeForHistory() async throws {
    let scene = FinishLaterDemo.later
    let demo = scene.plan(from: StudentDemoSeed.makePlanView())
    let day = demo.days[1]
    let training = try Date("2026-12-24T12:00:00Z", strategy: .iso8601)
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) {
      .planned($0.plannedLog)
    }
    var row = try #require(TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []).first)
    row.completed = true
    row.actualWeight = 120
    try queue.enqueue(
      dayID: day.id, trainingDate: day.scheduledDate, draft: row,
      recordedAt: training, loggedDate: "2026-12-24", isMakeup: true)
    let history = InMemoryE1RMRepository()
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: demo])),
      logs: InMemoryStudentTrainingLogRepository(), e1rm: history, setSyncQueue: queue,
      calendar: PlanCalendarDayIdentity.utcCalendar, now: { training.addingTimeInterval(86400) })
    await model.load(dayID: demo.days[3].id, studentID: student)
    await queue.drain()
    let points = try await history.fetchHistory(studentId: student, exerciseId: row.exerciseID)
    let events = try await history.prEvents(studentId: student, since: .distantPast)
    #expect(points.first?.computedAt == training)
    #expect(events.first?.occurredAt == training)
  }

  @Test func finishLaterAnotherSetDuringSilentRefreshPreservesBothDays() async throws {
    let demo = FinishLaterDemo.silent.plan(from: StudentDemoSeed.makePlanView())
    let store = TestStudentPlanStore(seed: [student: demo])
    let logs = RefreshingLogs()
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) {
      .planned(try await logs.recordSet($0.plannedLog))
    }
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: store), logs: logs, setSyncQueue: queue)
    await model.load(dayID: demo.days[2].id, studentID: student)
    let prior = demo.days[1]
    let silent = prior.replacingCompletion(completedAt: Date(), source: "silent")
    let server = StudentPlanView(
      cycleID: demo.cycleID, weekIndex: 4, startDate: demo.startDate,
      days: demo.days.map { $0.id == prior.id ? silent : $0 })
    await store.savePublishedProjection(server, forStudent: student)
    for row in TodayWorkoutViewModel.makeDrafts(for: prior, existingLogs: []) {
      _ = try await logs.recordSet(
        TodayWorkoutViewModel.makeLog(
          from: row, studentID: student, completed: true, failed: false, loggedAt: prior.date))
    }
    logs.onNextRead = { #expect(await model.commitSet(rowIndex: 1)) }
    #expect(await model.commitSet(rowIndex: 0))
    await queue.drain()
    #expect(model.openSetCount(for: silent) == 0)
    #expect(TrainingSetProgress(model.currentDrafts ?? []).done == 2)
    #expect(model.currentDay?.id == demo.days[2].id)
  }
}

@MainActor private final class RefreshingLogs: StudentTrainingLogRepository {
  var onNextRead: (() async -> Void)?
  private let base = InMemoryStudentTrainingLogRepository()
  func recordSet(_ log: StudentSetLog) async throws -> StudentSetLog {
    try await base.recordSet(log)
  }
  func fetchLogs(studentID: UUID, in dateRange: ClosedRange<Date>) async throws -> [StudentSetLog] {
    let records = try await base.fetchLogs(studentID: studentID, in: dateRange)
    let action = onNextRead
    onNextRead = nil
    await action?()
    return records
  }
  func fetchLogsForExercise(studentID: UUID, planExerciseID: UUID) async throws -> [StudentSetLog] {
    try await base.fetchLogsForExercise(studentID: studentID, planExerciseID: planExerciseID)
  }
}

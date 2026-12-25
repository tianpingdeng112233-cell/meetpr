import CoreModels
import Foundation
import RepositoryContracts
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor
@Suite struct TrainingPageTests {
  let student = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()

  private func makeModel(defaults: UserDefaults = .standard) -> TodayWorkoutViewModel {
    TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(
        store: TestStudentPlanStore(seed: [student: plan])),
      logs: InMemoryStudentTrainingLogRepository(), effortDefaults: defaults)
  }

  @Test func entryExpandsOnceAndReturningFindsFirstUnfinishedExercise() async throws {
    let model = makeModel()
    let day = plan.days[3]
    await model.load(dayID: day.id, studentID: student)
    let first = try #require(model.allDaySheet.first?.id)
    let next = try #require(model.allDaySheet.dropFirst().first?.id)
    model.enterTrainingPage()
    #expect(model.expandedAllDayExerciseID == first)
    model.toggleAllDayExpansion(first)
    await model.load(dayID: day.id, studentID: student)
    model.enterTrainingPage()
    #expect(model.expandedAllDayExerciseID == nil)
    #expect(await model.toggleAllDayExercise(first))
    model.toggleAllDayExpansion(next)
    await model.load(dayID: plan.days[1].id, studentID: student)
    model.enterTrainingPage()
    #expect(model.expandedAllDayExerciseID == model.allDaySheet.first?.id)
    await model.load(dayID: day.id, studentID: student)
    model.enterTrainingPage()
    #expect(model.expandedAllDayExerciseID == next)
    #expect(await model.completeCurrentDay())
    model.leaveTrainingPage()
    model.enterTrainingPage()
    #expect(model.expandedAllDayExerciseID == nil)
  }

  @Test func confirmationKeepsItsContentWhileTheRewardIsBeingPrepared() async throws {
    let model = makeModel()
    await model.load(dayID: plan.days[3].id, studentID: student)
    await model.requestFinish()
    let presentation = FinishConfirmationPresentation()
    presentation.update(for: model, reduceMotion: true)
    let host = Text("Tab").modifier(FinishConfirmationHost(presentation: presentation))
    let background = try host.inspect().find(text: "Tab")
    #expect(!background.allowsHitTesting())
    #expect(try background.accessibilityHidden())
    let dialog = try host.inspect().find(FinishConfirmation.self).actualView()
    let title = StudentStrings.localized(.finishNone)
    _ = try dialog.inspect().find(text: title)
    await model.confirmFinish(skipReminder: false)
    #expect(model.finishConfirmation == nil)
    #expect(model.completionPhase == .celebration)
    #expect(presentation.model === model)
    _ = try dialog.inspect().find(text: title)
    presentation.update(for: model, reduceMotion: true)
    #expect(presentation.model == nil && presentation.progress == nil)
  }

  @Test func confirmationDefersWritesAndOnlyConfirmCanDisableReminder() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = makeModel(defaults: defaults)
    await model.load(dayID: plan.days[3].id, studentID: student)
    let initial = try #require(model.currentDrafts)
    await model.requestFinish()
    #expect(model.finishConfirmation?.done == 0)
    #expect(model.finishConfirmation?.remaining == initial.count)
    model.cancelFinish()
    #expect(model.currentDrafts == initial)
    #expect(model.currentDay?.completedAt == nil)
    #expect(model.completionPhase == nil)
    await model.cycleSetResult(id: initial[0].id)
    await model.requestFinish()
    #expect(model.finishConfirmation?.remaining == initial.count - 1)
    #expect(model.currentDay?.completedAt == nil)
    await model.confirmFinish(skipReminder: true)
    #expect(model.completionPhase == .celebration)
    #expect(model.currentDrafts?.filter { $0.filledBy == "hold" }.count == initial.count - 1)
    #expect(!model.remindsBeforeFinishing)
    let next = makeModel(defaults: defaults)
    await next.load(dayID: plan.days[1].id, studentID: student)
    await next.requestFinish()
    #expect(next.finishConfirmation == nil)
    #expect(next.completionPhase == .celebration)
    defaults.set(true, forKey: FinishReminder.key(student))
    #expect(next.remindsBeforeFinishing)
  }

  @Test func trainingPageShowsBenchSuggestionsFromThePreviousWorkout() async throws {
    let demo = TrainingFlowDemoScenario.trainingPage(StudentDemoSeed.makePlanView())
    let history = StudentDemoSeed.makeE1RMHistory(studentID: student, trainingPage: true)
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: demo])),
      logs: InMemoryStudentTrainingLogRepository(),
      e1rm: InMemoryE1RMRepository(seedPoints: history))
    await model.load(dayID: demo.days[3].id, studentID: student)
    let rows = try #require(model.currentDrafts)
    #expect(rows.compactMap { model.allDayWeightHint(for: $0) }.count == 4)
    #expect(rows.prefix(4).allSatisfy { $0.actualWeight == nil })
    let previous = try #require(demo.days[1].exercises.first?.prescribedSets.first)
    #expect(history.contains { $0.family == .bench && $0.setLogId == previous.id })
  }

  @Test func trainingPageDemoStartsWithFourteenBlankSets() {
    let demo = TrainingFlowDemoScenario.trainingPage(StudentDemoSeed.makePlanView())
    let day = demo.days[3]
    #expect(demo.days.prefix(3).allSatisfy { $0.completedAt != nil })
    #expect(day.completedAt == nil)
    let exercises = day.exercises
    #expect(exercises.map { $0.exercise.name } == ["竞技卧推", "暂停卧推", "杠铃划船", "绳索面拉"])
    #expect(exercises.map { $0.prescribedSets.count } == [4, 3, 4, 3])
    #expect(exercises[0].notes == "脚跟踩稳，杠铃在胸口停稳再推。")
    #expect(exercises[0].prescribedSets.allSatisfy { $0.weightKg == nil && $0.rpe == 8 })
    let progress = TrainingSetProgress(TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []))
    #expect(progress.done == 0 && progress.total == 14)
  }

  @Test func mixedExerciseAndSetChecksKeepProgressLiveWithoutAdvancingExpansion() async throws {
    let model = makeModel()
    await model.load(dayID: plan.days[3].id, studentID: student)
    model.enterTrainingPage()
    let groups = model.allDaySheet
    let first = try #require(groups.first)
    let second = try #require(groups.dropFirst().first)
    let third = try #require(groups.last)
    #expect(await model.toggleAllDayExercise(first.id))
    for row in second.rows { await model.cycleSetResult(id: row.id) }
    #expect(model.expandedAllDayExerciseID == second.id)
    #expect(model.allDaySheet[1].node == .completed)
    model.leaveTrainingPage()
    model.enterTrainingPage()
    #expect(model.expandedAllDayExerciseID == third.id)
    let row = try #require(first.rows.first)
    await model.cycleSetResult(id: row.id)
    await model.cycleSetResult(id: row.id)
    #expect(model.allDaySheet[0].node == .current)
    #expect(TrainingSetProgress(model.allDaySheet[0].rows).remaining == 1)
  }

  @Test func reminderIsAccountScopedAndReenabledImmediately() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let other = UUID()
    let store = TestStudentPlanStore(seed: [student: plan, other: plan])
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: store),
      logs: InMemoryStudentTrainingLogRepository(), effortDefaults: defaults)
    defaults.set(false, forKey: FinishReminder.key(student))
    await model.load(dayID: plan.days[0].id, studentID: student)
    #expect(!model.remindsBeforeFinishing)
    await model.load(dayID: plan.days[0].id, studentID: other)
    await model.requestFinish()
    #expect(model.finishConfirmation != nil)
    await model.load(dayID: plan.days[0].id, studentID: student)
    #expect(model.finishConfirmation == nil)
    defaults.set(true, forKey: FinishReminder.key(student))
    await model.requestFinish()
    #expect(model.finishConfirmation != nil)
    model.cancelFinish()
    await model.confirmFinish(skipReminder: true)
    #expect(model.remindsBeforeFinishing)
    #expect(model.currentDay?.completedAt == nil)
  }

  @Test func finishWithZeroPrescribedSetsDoesNotAsk() async throws {
    let day = StudentPlanDay(id: UUID(), date: Date(), exercises: [])
    let empty = StudentPlanView(cycleID: UUID(), weekIndex: 1, startDate: day.date, days: [day])
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: empty])),
      logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: day.id, studentID: student)
    await model.requestFinish()
    #expect(model.finishConfirmation == nil)
    #expect(model.completionPhase == .celebration)
  }

  @Test func automaticDayCompletionKeepsReopenedExercisesComplete() async throws {
    let model = makeModel()
    await model.load(dayID: plan.days[3].id, studentID: student)
    let groups = model.allDaySheet
    let first = try #require(groups.first)
    let last = try #require(groups.last)
    for group in groups.dropLast() {
      #expect(await model.toggleAllDayExercise(group.id))
    }
    #expect(await model.toggleAllDayExercise(first.id))
    #expect(model.allDaySheet.first?.node == .completed)
    #expect(model.expandedAllDayExerciseID == first.id)
    for row in last.rows { await model.cycleSetResult(id: row.id) }
    #expect(model.completionPhase == .celebration)
    #expect(model.allDaySheet.allSatisfy { $0.node == .completed })
    model.completionPhase = nil
    #expect(await model.toggleAllDayExercise(first.id))
    #expect(model.allDaySheet.first?.node == .completed)
    #expect(model.expandedAllDayExerciseID == first.id)
    #expect(TrainingSetProgress(model.allDaySheet[0].rows).fraction == 1)
  }
}

extension TrainingPageTests {
  @Test func exerciseCheckSavesExtraSetAfterPrescribedRowsAndAdvances() async throws {
    let model = makeModel()
    await model.load(dayID: plan.days[3].id, studentID: student)
    model.enterTrainingPage()
    let first = try #require(model.allDaySheet.first)
    let next = try #require(model.allDaySheet.dropFirst().first)
    for row in first.rows {
      let index = try #require(model.currentDrafts?.firstIndex { $0.id == row.id })
      #expect(await model.commitSet(rowIndex: index))
    }
    model.addExtraSet(exerciseID: first.id, copyLastVisible: true)
    let expanded = try #require(model.allDaySheet.first)
    #expect(expanded.rows.last?.isExtra == true)
    #expect(TrainingSetProgress(expanded.rows).remaining == 0)
    #expect(expanded.node != .completed)
    #expect(await model.toggleAllDayExercise(first.id))
    let saved = try #require(model.allDaySheet.first?.rows.last)
    #expect(saved.hasSavedRecord && saved.completed)
    #expect(model.expandedAllDayExerciseID == next.id)
  }
}

extension TrainingPageTests {
  @Test(arguments: [false, true])
  func finishLaterReplacesOnlyAnUnsentDifferentChoice(later: Bool) async throws {
    let dayID = plan.days[0].id
    let storage = MemorySetSyncStorage()
    let gate = try WorkoutCompletionGate(studentID: student, storage: storage)
    let fill = [
      DayCompletionFill(planExerciseID: UUID(), setIndex: 1, weightKg: 80, reps: 5, rpe: nil)
    ]
    let date = "2026-12-25"
    try gate.request(
      dayID: dayID, actualCompletionDate: date, fill: later ? fill : nil, finishLater: !later)
    func changeChoice() throws {
      try gate.request(
        dayID: dayID, actualCompletionDate: date, fill: later ? nil : fill, finishLater: later)
    }
    do {
      _ = try await gate.completeIfReady(dayID: dayID, setsSynced: true, videosDelivered: true) {
        #expect(throws: PlanDayCompletionError.self) { try changeChoice() }
        throw URLError(.badServerResponse)
      }
    } catch let error as URLError {
      #expect(error.code == .badServerResponse)
    }
    #expect(throws: PlanDayCompletionError.self) {
      try gate.request(dayID: dayID, actualCompletionDate: "2026-12-26", finishLater: later)
    }
    try changeChoice()
    #expect(gate.fill(dayID: dayID) == (later ? nil : fill))
    try gate.request(
      dayID: dayID, actualCompletionDate: date, fill: later ? nil : [], finishLater: later)
    let restored = try WorkoutCompletionGate(studentID: student, storage: storage)
    #expect(restored.pendingDays == [dayID])
    #expect(restored.finishesLater(dayID: dayID) == later)
    #expect(restored.fill(dayID: dayID) == (later ? nil : []))
  }

  @Test func finishLaterOldDayShowsOnlyActionableExerciseChecks() async throws {
    let demo = FinishLaterDemo.later.plan(from: plan)
    let day = demo.days[1]
    let added = [false, true].map { completed in
      StudentAddedSetLog(
        id: UUID(), studentID: student, planDayID: day.id, exerciseID: UUID(), setIndex: 0,
        loggedAt: day.date, weightKg: 20, reps: 5, completed: completed)
    }
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: demo])),
      logs: InMemoryStudentTrainingLogRepository(
        seed: FinishLaterDemo.later.logs(in: demo, studentID: student), added: added))
    await model.load(dayID: day.id, studentID: student)
    let drafts = try #require(model.currentDrafts)
    #expect(model.openSetCount(for: day) == 7)
    let sheet = AllDaySheetView(
      presentation: TodayWorkoutPresentation(
        day: day, drafts: drafts, references: [:], started: false),
      viewModel: model, editable: false, today: .now, onVideo: { _ in }, onNote: { _ in })
    let view = try sheet.inspect()
    let blocked = added[0].exerciseID
    _ = try view.find(viewWithAccessibilityIdentifier: "allDay.expand.\(blocked)")
    let checks = view.findAll { try $0.accessibilityIdentifier() == "allDay.complete.\(blocked)" }
    #expect(checks.isEmpty)
    _ = try view.find(viewWithAccessibilityIdentifier: "allDay.complete.\(day.exercises[2].id)")
    for id in [day.exercises[0].id, added[1].exerciseID] {
      let check = try view.find(viewWithAccessibilityIdentifier: "allDay.complete.\(id)")
      let label = try check.accessibilityLabel().string()
      #expect(label == StudentStrings.localized(.allDayExpandExercise))
      #expect(await model.toggleAllDayExercise(id))
      #expect(model.expandedAllDayExerciseID == id)
      #expect(await model.toggleAllDayExercise(id))
      #expect(model.expandedAllDayExerciseID == nil)
      #expect(model.currentDrafts == drafts)
    }
  }

  @Test func completedDayFillsSkippedExerciseBarsWithoutCheckingRows() async throws {
    let day = plan.days[3].replacingCompletion(completedAt: .now, source: "manual")
    let finished = StudentPlanView(
      cycleID: plan.cycleID, weekIndex: 1, startDate: day.date, days: [day])
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: finished])),
      logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: day.id, studentID: student)
    let drafts = try #require(model.currentDrafts)
    #expect(model.currentDay?.completedAt != nil)
    #expect(model.allDaySheet.contains { $0.node != .completed })
    let sheet = AllDaySheetView(
      presentation: TodayWorkoutPresentation(
        day: day, drafts: drafts, references: [:], started: false),
      viewModel: model, editable: false, today: day.date, onVideo: { _ in }, onNote: { _ in })
    let bars = try sheet.inspect().findAll(ExerciseProgressBar.self).map { try $0.actualView() }
    #expect(bars.count == day.exercises.count && !bars.isEmpty)
    #expect(bars.allSatisfy { $0.node == .completed })
    #expect(bars.allSatisfy { $0.progress.done == 0 })
    #expect(bars.allSatisfy { $0.fraction == 0 })
    #expect(model.allDaySheet.first?.node == .current)
  }
}

extension TrainingPageTests {
  @Test func finishLaterUpgradeAsksAgainWithoutChangingOldPreference() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let old = "meetpr.finishReminder.\(student)"
    defaults.set(false, forKey: old)
    let model = makeModel(defaults: defaults)
    await model.load(dayID: plan.days[3].id, studentID: student)
    await model.requestFinish()
    #expect(model.finishConfirmation?.done == 0)
    #expect(model.remindsBeforeFinishing)
    #expect(defaults.object(forKey: old) as? Bool == false)
  }
}

extension TrainingPageTests {
  @Test func finishLaterLeavesAllUncheckedRowsAndAllowsUndo() async throws {
    let model = makeModel()
    await model.load(dayID: plan.days[3].id, studentID: student)
    let group = try #require(model.allDaySheet.first)
    await model.requestFinish()
    await model.confirmFinish(skipReminder: true, later: true)
    #expect(model.currentDay?.completedAt == nil)
    #expect(model.remindsBeforeFinishing)
    model.cancelFinish()
    model.enterTrainingPage()
    await model.cycleSetResult(id: group.rows[0].id)
    model.addExtraSet(exerciseID: group.id, copyLastVisible: true)
    _ = model.addWarmupSet(exerciseID: group.id)
    let before = try #require(model.currentDrafts)
    #expect(before.contains { $0.isExtra && !$0.isWarmup })
    #expect(before.contains { $0.isWarmup })
    await model.requestFinish()
    let progress = try #require(model.finishConfirmation)
    #expect(progress.done == 1)
    await model.confirmFinish(skipReminder: true, later: true)
    #expect(model.remindsBeforeFinishing)
    #expect(model.currentDay?.completionSource == "manual")
    #expect(model.completionPhase == .celebration)
    #expect(model.expandedAllDayExerciseID == nil)
    #expect(model.currentDrafts == before)
    model.completionPhase = nil
    #expect(await model.undoCurrentDayCompletion())
    #expect(model.currentDay?.completedAt == nil)
    #expect(TrainingSetProgress(model.currentDrafts ?? []) == progress)
  }
}

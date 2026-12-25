import CoreModels
import Foundation
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor
@Suite struct ExerciseAdvanceTests {
  let student = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()

  private func workout() async -> TodayWorkoutViewModel {
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: plan.days[3].id, studentID: student)
    model.enterTrainingPage()
    return model
  }

  @Test func wholeExerciseSkipsFinishedAndWrapsToFirstUnfinished() async throws {
    let model = await workout()
    let groups = model.allDaySheet
    try #require(groups.count == 3)
    #expect(await model.toggleAllDayExercise(groups[1].id))
    #expect(model.expandedAllDayExerciseID == groups[2].id)
    #expect(await model.toggleAllDayExercise(groups[2].id))
    #expect(model.expandedAllDayExerciseID == groups[0].id)
  }

  @Test(arguments: [false, true])
  func lastSavedResultAdvancesAfterFeedback(failed: Bool) async throws {
    let model = await workout()
    let clock = SetSyncTestClock()
    model.exerciseAdvanceSleep = { delay in
      #expect(delay == .milliseconds(600))
      await clock.sleep()
    }
    let first = try #require(model.allDaySheet.first)
    let last = try #require(first.rows.last)
    let next = model.allDaySheet[1]
    for row in first.rows.dropLast() { await model.cycleSetResult(id: row.id) }
    if failed {
      #expect(await model.commitSet(rowIndex: first.rows.count - 1, failed: true))
    } else {
      await model.cycleSetResult(id: last.id)
    }
    #expect(model.expandedAllDayExerciseID == first.id)
    #expect(model.allDaySheet.first?.node == .completed)
    try #require(model.finishingExerciseID == first.id)
    await clock.waitUntilSleeping()
    clock.advance()
    try await waitForSetSync { model.finishingExerciseID == nil }
    #expect(model.expandedAllDayExerciseID == next.id)
    #expect(model.exerciseScrollTarget == next.id)
  }

  enum Interruption: CaseIterable {
    case expand, edit, note, video, leave, day, account, finish, clear, extra
  }

  @Test(arguments: Interruption.allCases)
  func interactionCancelsEvenIfOriginalExerciseStaysOpen(_ action: Interruption) async throws {
    let model = await workout()
    let clock = SetSyncTestClock()
    var resumed = false
    model.exerciseAdvanceSleep = { _ in
      await clock.sleep()
      resumed = true
    }
    let first = try #require(model.allDaySheet.first)
    let last = try #require(first.rows.last)
    for row in first.rows { await model.cycleSetResult(id: row.id) }
    try #require(model.finishingExerciseID == first.id)
    await clock.waitUntilSleeping()

    let sheet = AllDaySheetView(
      presentation: TodayWorkoutPresentation(
        day: plan.days[3], drafts: try #require(model.currentDrafts), references: [:],
        started: false),
      viewModel: model, editable: true, today: .now, onVideo: { _ in }, onNote: { _ in })
    switch action {
    case .expand:
      model.toggleAllDayExpansion(model.allDaySheet[2].id)
      model.toggleAllDayExpansion(first.id)
    case .edit:
      WorkoutKeypadSession().openAllDay(draft: last, viewModel: model, field: .reps)
    case .note, .video:
      let block = try sheet.inspect().find(AllDayExerciseBlock.self).actualView()
      let open = action == .note ? block.onNote : block.onVideo
      open(last)
    case .leave: model.leaveTrainingPage()
    case .day: await model.load(dayID: plan.days[1].id, studentID: student)
    case .account: await model.load(dayID: plan.days[3].id, studentID: UUID(), preloadedPlan: plan)
    case .finish:
      await model.requestFinish()
      model.cancelFinish()
    case .clear:
      await model.cycleSetResult(id: last.id)
      await model.cycleSetResult(id: last.id)
    case .extra: model.addExtraSet(exerciseID: first.id, copyLastVisible: true)
    }
    let selected = model.expandedAllDayExerciseID
    clock.advance()
    try await waitForSetSync { resumed }
    #expect(model.finishingExerciseID == nil)
    #expect(model.expandedAllDayExerciseID == selected)
    #expect(model.exerciseScrollTarget == nil)
  }

  @Test func lastOfDayLeavesNoExerciseOpen() async throws {
    let model = await workout()
    let groups = model.allDaySheet
    for group in groups.dropLast() { #expect(await model.toggleAllDayExercise(group.id)) }
    let last = try #require(groups.last)
    for row in last.rows { await model.cycleSetResult(id: row.id) }
    #expect(model.completionPhase == .celebration)
    #expect(model.expandedAllDayExerciseID == nil)
    #expect(model.finishingExerciseID == nil)
  }

  @Test func coachNoteStaysHighlightedDuringFeedback() async throws {
    let demo = TrainingFlowDemoScenario.trainingPage(StudentDemoSeed.makePlanView())
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: demo])),
      logs: InMemoryStudentTrainingLogRepository())
    let day = demo.days[3]
    await model.load(dayID: day.id, studentID: student)
    model.enterTrainingPage()
    let first = try #require(model.allDaySheet.first)
    for row in first.rows { await model.cycleSetResult(id: row.id) }
    let sheet = AllDaySheetView(
      presentation: TodayWorkoutPresentation(
        day: day, drafts: try #require(model.currentDrafts), references: [:], started: false),
      viewModel: model, editable: true, today: .now, onVideo: { _ in }, onNote: { _ in })
    try #require(model.finishingExerciseID == first.id)
    #expect(try sheet.inspect().find(ExerciseCoachNote.self).actualView().highlighted)
    model.leaveTrainingPage()
  }

  @Test func greenCheckOnlyTogglesExpansionAndClearingASetReopensProgress() async throws {
    let model = await workout()
    let first = try #require(model.allDaySheet.first)
    let row = try #require(first.rows.first)
    #expect(await model.toggleAllDayExercise(first.id))
    let saved = model.currentDrafts
    for expanded in [true, false] {
      #expect(await model.toggleAllDayExercise(first.id))
      #expect(model.expandedAllDayExerciseID == (expanded ? first.id : nil))
      #expect(model.allDaySheet.first?.node == .completed)
      #expect(model.currentDrafts == saved)
      #expect(model.inlineCompletionFeedback == 1)
      let sheet = AllDaySheetView(
        presentation: TodayWorkoutPresentation(
          day: plan.days[3], drafts: try #require(model.currentDrafts),
          references: [:], started: false),
        viewModel: model, editable: true, today: .now, onVideo: { _ in }, onNote: { _ in })
      let button = try sheet.inspect().find(
        viewWithAccessibilityIdentifier:
          "allDay.complete.\(first.id)")
      let label = try button.accessibilityLabel().string()
      #expect(
        label
          == StudentStrings.localized(expanded ? .allDayCollapseExercise : .allDayExpandExercise))
    }
    model.toggleAllDayExpansion(first.id)
    await model.cycleSetResult(id: row.id)
    #expect(model.finishingExerciseID == nil)
    await model.cycleSetResult(id: row.id)
    #expect(model.allDaySheet.first?.node == .current)
    await model.cycleSetResult(id: row.id)
    #expect(model.allDaySheet.first?.node == .completed)
    #expect(model.finishingExerciseID == first.id)
    model.leaveTrainingPage()
  }

  @Test func onlyAutomaticExpansionRequestsOneTitleVisibilityCheck() async throws {
    let model = await workout()
    let groups = model.allDaySheet
    #expect(model.exerciseScrollTarget == nil)
    model.toggleAllDayExpansion(groups[1].id)
    #expect(model.exerciseScrollTarget == nil)
    #expect(await model.toggleAllDayExercise(groups[1].id))
    #expect(await model.toggleAllDayExercise(groups[0].id))
    #expect(model.expandedAllDayExerciseID == groups[2].id)
    #expect(model.exerciseScrollTarget == groups[2].id)
    let visible = CGRect(x: 0, y: 80, width: 390, height: 600)
    func title(at top: CGFloat) -> ExerciseTitleFrame {
      ExerciseTitleFrame(
        id: groups[2].id, frame: CGRect(x: 10, y: top, width: 350, height: 48))
    }
    #expect(!title(at: 80).needsScroll(in: visible, dockTop: 630))
    #expect(!title(at: 582).needsScroll(in: visible, dockTop: 630))
    #expect(title(at: 583).needsScroll(in: visible, dockTop: 630))
    #expect(title(at: 79).needsScroll(in: visible, dockTop: nil))
    #expect(title(at: 640).needsScroll(in: visible, dockTop: nil))
    #expect(title(at: 415).needsScroll(in: visible, dockTop: 630, panelTop: 450))
    model.didCheckExerciseTitle(groups[2].id)
    #expect(model.exerciseScrollTarget == nil)
  }

  @Test func rapidChecksRefreshAndFoldingKeepBarInSync() async throws {
    let model = await workout()
    let first = try #require(model.allDaySheet.first)
    let day = plan.days[3]
    try #require(first.rows.count >= 3)
    let clock = SetSyncTestClock()
    var waits = 0
    model.exerciseAdvanceSleep = { _ in
      waits += 1
      await clock.sleep()
    }
    func fraction() throws -> CGFloat {
      let sheet = AllDaySheetView(
        presentation: TodayWorkoutPresentation(
          day: day, drafts: try #require(model.currentDrafts), references: [:], started: false),
        viewModel: model, editable: true, today: .now, onVideo: { _ in }, onNote: { _ in })
      let bar = try sheet.inspect().find(ExerciseProgressBar.self).actualView()
      return bar.progress.fraction
    }
    let writes = first.rows.prefix(2).map { row in
      Task { await model.cycleSetResult(id: row.id) }
    }
    for write in writes { await write.value }
    let partial = 2 / CGFloat(first.rows.count)
    #expect(try fraction() == partial)
    await model.load(dayID: day.id, studentID: student)
    #expect(try fraction() == partial)
    model.toggleAllDayExpansion(first.id)
    #expect(try fraction() == partial)
    model.toggleAllDayExpansion(first.id)
    #expect(try fraction() == partial)
    for row in first.rows.dropFirst(2) { await model.cycleSetResult(id: row.id) }
    try #require(model.finishingExerciseID == first.id)
    await clock.waitUntilSleeping()
    await model.load(dayID: day.id, studentID: student)
    clock.advance()
    try await waitForSetSync { model.finishingExerciseID == nil }
    #expect(waits == 1)
    #expect(model.expandedAllDayExerciseID == model.allDaySheet[1].id)
    #expect(try fraction() == 1)
  }

}

extension ExerciseAdvanceTests {
  @Test func failedFinalWriteLeavesTheExerciseOpenUntilRetry() async throws {
    let day = plan.days[3]
    let logs = FailOnceTrainingLogRepository(failingAttempt: day.exercises[0].prescribedSets.count)
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: logs)
    await model.load(dayID: day.id, studentID: student)
    model.enterTrainingPage()
    let first = try #require(model.allDaySheet.first)
    for row in first.rows { await model.cycleSetResult(id: row.id) }
    #expect(model.actionErrorMessage != nil)
    #expect(model.finishingExerciseID == nil)
    #expect(model.expandedAllDayExerciseID == first.id)
    #expect(model.allDaySheet.first?.node == .current)
    #expect(await model.toggleAllDayExercise(first.id))
    #expect(model.expandedAllDayExerciseID == model.allDaySheet[1].id)
  }

  @Test func offlineFinalCheckSkipsFinishedExerciseOnce() async throws {
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) { _ in
      throw URLError(.notConnectedToInternet)
    }
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
      logs: InMemoryStudentTrainingLogRepository(), setSyncQueue: queue)
    let day = plan.days[3]
    await model.load(dayID: day.id, studentID: student)
    model.enterTrainingPage()
    var waits = 0
    model.exerciseAdvanceSleep = { _ in waits += 1 }
    let groups = model.allDaySheet
    #expect(await model.toggleAllDayExercise(groups[1].id))
    model.toggleAllDayExpansion(groups[0].id)
    for row in groups[0].rows { await model.cycleSetResult(id: row.id) }
    try await waitForSetSync { model.expandedAllDayExerciseID == groups[2].id }
    #expect(waits == 1)
    #expect(queue.pendingCount(dayID: day.id) > 0)
  }

  @Test func blankStudentAddedExerciseStillAllowsUndo() async throws {
    let model = await workout()
    let exercise = try #require(plan.days[2].exercises.first?.exercise)
    model.addStudentExercise(exercise)
    let added = try #require(model.allDaySheet.last)
    try #require(added.rows.first?.isStudentAdded == true)
    #expect(await model.toggleAllDayExercise(added.id))
    #expect(model.allDaySheet.last?.node == .completed)
    #expect(await model.toggleAllDayExercise(added.id))
    #expect(model.allDaySheet.last?.node != .completed)
    #expect(model.expandedAllDayExerciseID == added.id)
  }

  @Test func typingOnAlreadyOpenKeypadCancelsPendingAdvance() async throws {
    let model = await workout()
    let first = try #require(model.allDaySheet.first)
    let last = try #require(first.rows.last)
    let keypad = WorkoutKeypadSession()
    keypad.openAllDay(draft: last, viewModel: model, field: .reps)
    for row in first.rows { await model.cycleSetResult(id: row.id) }
    try #require(model.finishingExerciseID == first.id)
    keypad.update("4")
    #expect(model.finishingExerciseID == nil)
    #expect(model.expandedAllDayExerciseID == first.id)
    #expect(keypad.current?.rowID == last.id)
    keypad.dismiss()
  }

  @Test(arguments: [false, true])
  func automaticSelectionOnlyCancelsAdvanceWhenDayChanges(sameDay: Bool) async throws {
    let day = plan.days[3]
    let source =
      sameDay
      ? StudentPlanView(
        cycleID: plan.cycleID, weekIndex: 1, startDate: day.date, days: [day])
      : plan
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: source])),
      logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: day.id, studentID: student)
    model.enterTrainingPage()
    let first = try #require(model.allDaySheet.first)
    let next = model.allDaySheet[1].id
    let clock = SetSyncTestClock()
    model.exerciseAdvanceSleep = { _ in await clock.sleep() }
    for row in first.rows { await model.cycleSetResult(id: row.id) }
    try #require(model.finishingExerciseID == first.id)
    await clock.waitUntilSleeping()
    await model.load(dayID: nil, studentID: student, preloadedPlan: source)
    #expect(model.currentDay?.id == source.days[0].id)
    #expect(model.finishingExerciseID == (sameDay ? first.id : nil))
    model.enterTrainingPage()
    clock.advance()
    try await waitForSetSync { model.finishingExerciseID == nil }
    if sameDay { #expect(model.expandedAllDayExerciseID == next) }
  }

  @Test(arguments: [false, true])
  func completedDayClosesAfterExtraCheckUnlessCelebrating(celebrating: Bool) async throws {
    let model = await workout()
    let groups = model.allDaySheet
    for group in groups { #expect(await model.toggleAllDayExercise(group.id)) }
    try #require(model.currentDay?.completedAt != nil)
    if !celebrating { model.completionPhase = nil }
    let first = groups[0]
    model.toggleAllDayExpansion(first.id)
    model.addExtraSet(exerciseID: first.id, copyLastVisible: true)
    try #require(model.allDaySheet.first?.node != .completed)
    #expect(await model.toggleAllDayExercise(first.id))
    #expect(model.allDaySheet.first?.rows.last?.hasSavedRecord == true)
    #expect(model.expandedAllDayExerciseID == (celebrating ? first.id : nil))
    #expect(model.exerciseScrollTarget == nil)
    #expect(model.completionPhase == (celebrating ? .celebration : nil))
  }

  @Test func completedDayClosesAfterClearingAndRecheckingPrescription() async throws {
    let model = await workout()
    let groups = model.allDaySheet
    for group in groups { #expect(await model.toggleAllDayExercise(group.id)) }
    try #require(model.currentDay?.completedAt != nil)
    model.completionPhase = nil
    let first = groups[0]
    model.toggleAllDayExpansion(first.id)
    let row = try #require(first.rows.first)
    await model.cycleSetResult(id: row.id)
    await model.cycleSetResult(id: row.id)
    try #require(model.allDaySheet.first?.node != .completed)
    let clock = SetSyncTestClock()
    model.exerciseAdvanceSleep = { _ in await clock.sleep() }
    await model.cycleSetResult(id: row.id)
    try #require(model.finishingExerciseID == first.id)
    await clock.waitUntilSleeping()
    #expect(model.expandedAllDayExerciseID == first.id)
    clock.advance()
    try await waitForSetSync { model.finishingExerciseID == nil }
    #expect(model.expandedAllDayExerciseID == nil)
    #expect(model.exerciseScrollTarget == nil)
    #expect(model.completionPhase == nil)
  }
}

import CoreModels
import Foundation
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor
@Test func allDayScreenShowsSecondTrainingDayForWednesday() throws {
  let monday = try Date("2026-12-21T00:00:00Z", strategy: .iso8601)
  let days = [1, 3, 5].map { weekday in
    StudentPlanDay(
      id: UUID(), weekNumber: 1, dayOfWeek: weekday,
      date: monday.addingTimeInterval(Double(weekday - 1) * 86_400), exercises: [])
  }
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore()),
    logs: InMemoryStudentTrainingLogRepository())
  model.applyPlanProjection(
    StudentPlanView(cycleID: UUID(), weekIndex: 1, startDate: monday, days: days))
  let sheet = AllDaySheetView(
    presentation: TodayWorkoutPresentation(
      day: days[1], drafts: [], references: [:], started: false),
    viewModel: model, editable: true, today: monday, onVideo: { _ in }, onNote: { _ in })
  let title = try sheet.inspect().find(ViewType.Text.self).string()
  #expect(title == StudentStrings.replacing(.allDaySummary, values: ["W1D2", "0"]))
}

@MainActor
private func makeAllDayScreen(
  dayState: TodayWorkoutDayState = .current, dockTop: CGFloat? = nil
) -> TodayWorkoutScreen<EmptyView> {
  let day = StudentAddedTestPlan.unsettledDemo().days[0]
  let drafts = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
  let presentation = TodayWorkoutPresentation(
    day: day, drafts: drafts, references: [:], started: false)
  return TodayWorkoutScreen<EmptyView>(
    content: .workout(presentation), weekCode: "W1D3", dayState: dayState,
    reviewCompleted: false, unreadCount: 0, showsNotifications: true, coachName: "Coach",
    showsAskCoach: false, isPreparingAskCoach: false,
    collapsedExercises: .constant([:]), sequenceContent: EmptyView(),
    onBackToToday: {}, onRefresh: {}, onHistory: {},
    onReadiness: {}, onNotifications: {}, onMessageCoach: {}, onAskCoach: {},
    onStart: {}, onQuickLog: {}, onEdit: { _ in }, onVideoAction: { _ in },
    onComplete: {}, completionDockTop: dockTop)
}

@MainActor
@Test func allDayScreenReservesOnlyCompletionDockOverlap() {
  let current = makeAllDayScreen(dockTop: 720)
  let completed = makeAllDayScreen(dayState: .completed(canUndo: true), dockTop: 708)
  #expect(current.completionBottomInset(scrollBottom: 800) == 80)
  #expect(completed.completionBottomInset(scrollBottom: 800) == 92)
  #expect(makeAllDayScreen().completionBottomInset(scrollBottom: 800) == 0)
  #expect(current.completionBottomInset(scrollBottom: 710) == 0)
}

@MainActor
@Test func allDayScreenStartsWithCollapsedExercisesAndNoRetiredEntries() throws {
  let screen = makeAllDayScreen()
  let inspected = try screen.inspect()
  #expect(try inspected.find(text: "W1").string() == "W1")
  let titles = inspected.findAll(ViewType.Text.self).compactMap { try? $0.string() }
  #expect(!titles.contains("回到今天") && !titles.contains("Back to today"))
  let rowIDs = inspected.findAll {
    (try? $0.accessibilityIdentifier().hasPrefix("allDay.row.")) == true
  }
  #expect(rowIDs.isEmpty)
  #expect(inspected.findAll { try $0.accessibilityIdentifier() == "todayWorkout.quickLog" }.isEmpty)
  #expect(inspected.findAll { try $0.accessibilityIdentifier() == "todayWorkout.history" }.isEmpty)
}

@MainActor
@Test func allDayScreenOnlyExpandsOneSlotAndKeepsRepeatedExerciseRowsIndependent() async throws {
  let original = StudentAddedTestPlan.unsettledDemo().days[0]
  let first = try #require(original.exercises.first)
  let second = StudentPlanExercise(
    id: UUID(), exercise: first.exercise, sequenceIndex: 1,
    prescribedSets: [PrescribedSet(id: UUID(), setIndex: 0, weightKg: 120, reps: 3)])
  let day = StudentPlanDay(id: original.id, date: original.date, exercises: [first, second])
  let plan = StudentPlanView(cycleID: UUID(), weekIndex: 1, startDate: day.date, days: [day])
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(
      store: TestStudentPlanStore(seed: [StudentDemoSeed.studentID: plan])),
    logs: InMemoryStudentTrainingLogRepository())
  await model.load(dayID: day.id, studentID: StudentDemoSeed.studentID)
  let drafts = try #require(model.currentDrafts)
  let presentation = TodayWorkoutPresentation(
    day: day, drafts: drafts, references: [:], started: false)
  var noted: UUID?
  let sheet = AllDaySheetView(
    presentation: presentation, viewModel: model, editable: true,
    today: day.date, onVideo: { _ in }, onNote: { noted = $0.planExerciseID })
  #expect(
    try sheet.inspect().findAll {
      (try? $0.accessibilityIdentifier().hasPrefix("allDay.row.")) == true
    }.isEmpty)
  try sheet.inspect().find(viewWithAccessibilityIdentifier: "allDay.expand.\(second.id)").button()
    .tap()
  #expect(model.expandedAllDayExerciseID == second.id)
  #expect(
    try sheet.inspect().findAll {
      (try? $0.accessibilityIdentifier().hasPrefix("allDay.row.")) == true
    }.count == 1)
  #expect(model.allDaySheet[1].hidesName)
  try sheet.inspect().find(viewWithAccessibilityIdentifier: "allDay.note.\(second.id)").button()
    .tap()
  #expect(noted == second.id)
  #expect(model.currentDrafts?.allSatisfy { !$0.hasSavedRecord } == true)
}

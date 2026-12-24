import CoreModels
import Foundation
import Testing

@testable import StudentKit

@MainActor
@Suite struct TrainingFlowTests {
  @Test func partitionFollowsPlanOrderAndRealResults() {
    let fixture = makeFixture()
    let untouched = fixture.presentation()
    let empty = TrainingExerciseProgress(exercises: untouched.exercises)
    #expect(empty.completed.isEmpty)
    #expect(empty.active?.stableIndex == 0)
    #expect(empty.remaining.map(\.stableIndex) == [1, 2])
  }

  @Test func partitionHandlesPartialSkippedFailedAssumedAndCancellation() {
    var fixture = makeFixture()
    fixture.drafts[0].completed = true
    #expect(TrainingExerciseProgress(exercises: fixture.presentation().exercises).completed.isEmpty)
    fixture.drafts[5].completed = true
    var progress = TrainingExerciseProgress(exercises: fixture.presentation().exercises)
    #expect(progress.completed.map(\.stableIndex) == [2])
    #expect(progress.active?.stableIndex == 0)
    fixture.drafts[1].completed = true
    fixture.drafts[2].failed = true
    progress = TrainingExerciseProgress(exercises: fixture.presentation().exercises.reversed())
    #expect(progress.completed.map(\.stableIndex) == [0, 2])
    #expect(progress.active?.stableIndex == 1)
    fixture.drafts[2].assumed = true
    #expect(
      TrainingExerciseProgress(exercises: fixture.presentation().exercises)
        .completed.map(\.stableIndex) == [2])
    for index in fixture.drafts.indices {
      fixture.drafts[index].completed = true
      fixture.drafts[index].assumed = false
    }
    progress = TrainingExerciseProgress(exercises: fixture.presentation().exercises)
    #expect(progress.completed.map(\.stableIndex) == [0, 1, 2])
    #expect(progress.active == nil && progress.remaining.isEmpty)
    fixture.drafts[1].completed = false
    progress = TrainingExerciseProgress(exercises: fixture.presentation().exercises)
    #expect(progress.completed.map(\.stableIndex) == [1, 2])
    #expect(progress.active?.stableIndex == 0)
  }

  @Test func countsOnlyPrescribedResults() {
    var drafts = makeFixture().drafts
    drafts[0].failed = true
    drafts[1].assumed = true
    drafts[1].filledBy = "hold"
    drafts[2].isExtra = true
    drafts[3].studentAddedDayID = UUID()
    drafts[4].isWarmup = true
    let progress = TrainingSetProgress(drafts)
    #expect(progress.done == 2)
    #expect(progress.total == 3)
    #expect(progress.remaining == 1)
    let empty = TrainingSetProgress(Array(drafts[2...4]))
    #expect(empty.total == 0)
    #expect(empty.fraction == 0)
  }

  @Test func segmentsAdvanceAndDistinguishFailure() {
    var drafts = Array(makeFixture().drafts.prefix(3))
    #expect(TrainingSetProgress.segments(drafts) == [.current, .upcoming, .upcoming])
    drafts[0].completed = true
    #expect(TrainingSetProgress.segments(drafts) == [.complete, .current, .upcoming])
    drafts[1].failed = true
    #expect(TrainingSetProgress.segments(drafts) == [.complete, .failed, .current])
    drafts[2].completed = true
    #expect(TrainingSetProgress.segments(drafts) == [.complete, .failed, .complete])
    drafts[0].assumed = true
    #expect(TrainingSetProgress.segments(drafts) == [.current, .failed, .complete])
  }

  @Test func completionDockShowsFinishForEditableDay() {
    #expect(
      makeFixture().presentation().completionDock(dayState: .current, showingHistory: false)
        == .finishToday)
  }

  @Test func completionDockSelectsCompletedAndHiddenStates() {
    func dock(
      _ dayState: TodayWorkoutDayState, history: Bool = false, waiting: Bool = false
    ) -> TrainingCompletionDockContent {
      var fixture = makeFixture()
      if case .completed = dayState {
        fixture.day = fixture.day.replacingCompletion(completedAt: Date(), source: "manual")
      }
      return fixture.presentation().completionDock(
        dayState: dayState, showingHistory: history, waitingForVideos: waiting)
    }
    #expect(dock(.completed(canUndo: true)) == .completed(showsUndo: true))
    #expect(dock(.completed(canUndo: false)) == .completed(showsUndo: false))
    #expect(dock(.current, history: true) == .none)
    #expect(dock(.completed(canUndo: true), history: true) == .none)
    #expect(dock(.upcoming(previousDay: nil)) == .none)
    #expect(dock(.current, waiting: true) == .finishToday)
    #expect(dock(.current, history: true, waiting: true) == .none)
    #expect(dock(.completed(canUndo: true), waiting: true) == .completed(showsUndo: true))
    var completedFixture = makeFixture()
    completedFixture.day = completedFixture.day.replacingCompletion(
      completedAt: Date(), source: "manual")
    #expect(
      completedFixture.presentation().completionDock(dayState: .current, showingHistory: false)
        == .none)
  }

  @Test func reviewImpressionFollowsVisibleDockBeforeProjectionGetsCompletionTime() {
    let presentation = makeFixture().presentation()
    let dock = presentation.completionDock(
      dayState: .completed(canUndo: false), showingHistory: false)
    #expect(presentation.day.completedAt == nil)
    #expect(dock == .completed(showsUndo: false))
    let sample = EventSample()
    let telemetry = ReviewTelemetry { _ in sample.recorder }
    if let day = presentation.reviewDayID(for: dock) {
      telemetry.record(.shown, entry: .dock, day: day, student: UUID())
    }
    #expect(sample.props("review").map { $0["plan_day_id"] } == [.id(presentation.day.id)])
    #expect(presentation.reviewDayID(for: .finishToday) == nil)
    #expect(presentation.reviewDayID(for: .none) == nil)
  }

  @Test func completionAlwaysDocksForEditableDay() {
    var fixture = makeFixture()
    for index in fixture.drafts.indices { fixture.drafts[index].completed = true }
    let done = fixture.presentation().completionAvailability(isEditable: true)
    #expect(done.button && done.sticky && !done.pill)
    fixture.drafts[5].completed = false
    let partial = fixture.presentation().completionAvailability(isEditable: true)
    #expect(partial.button && partial.sticky && !partial.pill)
    #expect(!fixture.presentation().completionAvailability(isEditable: false).button)
  }

  @Test func pageOrdersCompletedBeforeHeroAndRestoresAfterCancellation() {
    var fixture = makeFixture()
    for index in 0..<3 { fixture.drafts[index].completed = true }
    let partial = fixture.presentation().trainingFlow(isEditable: true)
    #expect(partial?.completed.map(\.stableIndex) == [0])
    #expect(
      partial?.completed.first?.trainingCompletedText
        == studentCopy("已完成 · 3 组", traditional: "已完成 · 3 組", english: "Completed · 3 sets"))
    #expect(partial?.hero?.stableIndex == 1)
    #expect(partial?.belowHero.map(\.stableIndex) == [2])
    for index in fixture.drafts.indices { fixture.drafts[index].completed = true }
    let done = fixture.presentation().trainingFlow(isEditable: true)
    #expect(done?.hero == nil)
    #expect(done?.completion.sticky == true)
    fixture.drafts[0].completed = false
    let undone = fixture.presentation().trainingFlow(isEditable: true)
    #expect(undone?.hero?.stableIndex == 0)
    #expect(undone?.completion.sticky == true)
    #expect(fixture.presentation().trainingFlow(isEditable: false) == nil)
    fixture.day = fixture.day.replacingCompletion(completedAt: Date(), source: "manual")
    #expect(fixture.presentation().trainingFlow(isEditable: true) == nil)
    #expect(makeFixture().presentation(started: false).trainingFlow(isEditable: true) == nil)
  }

  @Test func accessoryHeroDoesNotRepeatBelowAndNextAccessoryTakesItsPlace() throws {
    var fixture = makeFixture()
    for index in 0..<3 { fixture.drafts[index].completed = true }
    let presentation = fixture.presentation(started: false)
    let flow = try #require(presentation.trainingFlow(isEditable: true))
    #expect(presentation.accessoryExercise(isEditable: true)?.id == flow.hero?.id)
    #expect(flow.belowHero.map(\.stableIndex) == [2])

    for index in 3..<5 { fixture.drafts[index].completed = true }
    let advanced = try #require(fixture.presentation().trainingFlow(isEditable: true))
    #expect(advanced.completed.map(\.stableIndex) == [0, 1])
    #expect(advanced.hero?.stableIndex == 2)
    #expect(advanced.belowHero.isEmpty)

    fixture.drafts[3].completed = false
    let restored = try #require(fixture.presentation().trainingFlow(isEditable: true))
    #expect(restored.hero?.stableIndex == 1)
    #expect(restored.belowHero.map(\.stableIndex) == [2])
  }

  @Test func mainLiftHeroKeepsItsOwnGroupTableBelow() throws {
    let presentation = makeFixture().presentation()
    let flow = try #require(presentation.trainingFlow(isEditable: true))
    #expect(presentation.accessoryExercise(isEditable: true) == nil)
    #expect(flow.hero?.stableIndex == 0)
    #expect(flow.belowHero.map(\.stableIndex) == [0, 1, 2])
  }

  private func makeFixture() -> TrainingFlowFixture {
    let exercises = [3, 2, 1].enumerated().map { index, count in
      StudentPlanExercise(
        id: UUID(),
        exercise: Exercise(
          id: UUID(), name: "Exercise \(index)",
          exerciseType: index == 0 ? .mainLift : .accessory,
          isCompetitionLift: index == 0, muscleGroups: [], equipment: [], createdAt: Date()),
        sequenceIndex: index,
        prescribedSets: (0..<count).map {
          PrescribedSet(id: UUID(), setIndex: $0, weightKg: 60, reps: 5, rpe: 8)
        })
    }
    let day = StudentPlanDay(id: UUID(), date: Date(), exercises: exercises)
    return TrainingFlowFixture(
      day: day, drafts: TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []))
  }
}

private struct TrainingFlowFixture {
  var day: StudentPlanDay
  var drafts: [TodayWorkoutViewModel.SetRowDraft]

  func presentation(started: Bool = true) -> TodayWorkoutPresentation {
    TodayWorkoutPresentation(day: day, drafts: drafts, references: [:], started: started)
  }
}

import CoreModels
import Foundation
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

/// Spec 112 iOS follow-up: warm-up and extra sets (and student-added rows) delete by swiping left.
struct AllDaySwipeDeleteTests {
  @Test func onlyStudentOwnedRowsOutsideTheEditorCanSwipe() {
    #expect(AllDaySwipeDelete.canSwipe(isRemovableRow: true, editable: true, editing: false))
    #expect(!AllDaySwipeDelete.canSwipe(isRemovableRow: false, editable: true, editing: false))
    #expect(!AllDaySwipeDelete.canSwipe(isRemovableRow: true, editable: false, editing: false))
    #expect(!AllDaySwipeDelete.canSwipe(isRemovableRow: true, editable: true, editing: true))
  }

  @Test func horizontalDragFollowsFingerButNeverPastTheRevealOrRightward() {
    let width = AllDaySwipeDelete.revealWidth
    #expect(
      AllDaySwipeDelete.offset(open: false, translation: CGSize(width: -30, height: 4)) == -30)
    #expect(AllDaySwipeDelete.offset(open: false, translation: CGSize(width: 40, height: 0)) == 0)
    #expect(
      AllDaySwipeDelete.offset(open: false, translation: CGSize(width: -400, height: 0))
        == -width * 1.2)
    #expect(
      AllDaySwipeDelete.offset(open: true, translation: CGSize(width: 30, height: 0)) == -width + 30
    )
  }

  @Test func verticalDragsBelongToTheScrollView() {
    #expect(
      AllDaySwipeDelete.offset(open: false, translation: CGSize(width: -30, height: 60)) == nil)
    #expect(
      !AllDaySwipeDelete.settlesOpen(open: false, translation: CGSize(width: -80, height: 120)))
  }

  @Test func releaseSnapsOpenPastHalfAndClosesOtherwise() {
    let half = AllDaySwipeDelete.revealWidth / 2
    #expect(
      AllDaySwipeDelete.settlesOpen(open: false, translation: CGSize(width: -half - 1, height: 0)))
    #expect(
      !AllDaySwipeDelete.settlesOpen(open: false, translation: CGSize(width: -half + 1, height: 0)))
    #expect(
      !AllDaySwipeDelete.settlesOpen(open: true, translation: CGSize(width: half + 1, height: 0)))
    #expect(AllDaySwipeDelete.settlesOpen(open: true, translation: CGSize(width: 10, height: 0)))
  }
}

@MainActor
@Test(arguments: [true, false])
func firstAddedRowTeachesSwipeOnlyOncePerStudent(warmupFirst: Bool) async throws {
  let suite = "swipe-hint-\(UUID())"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let plan = StudentAddedTestPlan.unsettledDemo()
  let first = UUID()
  let second = UUID()
  let day = plan.days[0]
  let exercise = day.exercises[0].id
  func model() -> TodayWorkoutViewModel {
    TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(
        store: TestStudentPlanStore(seed: [first: plan, second: plan])),
      logs: InMemoryStudentTrainingLogRepository(), effortDefaults: defaults)
  }
  let workout = model()
  await workout.load(dayID: day.id, studentID: first)
  workout.addExtraSet(exerciseID: UUID())
  #expect(workout.swipeHint.rowID == nil)
  if warmupFirst {
    workout.addWarmupSet(exerciseID: exercise)
  } else {
    workout.addExtraSet(exerciseID: exercise)
  }
  let added = try #require(workout.currentDrafts?.last)
  #expect(workout.swipeHint.rowID == added.id)
  #expect(!workout.swipeHint.claim(for: UUID()))
  #expect(workout.swipeHint.claim(for: added.id))
  #expect(!workout.swipeHint.claim(for: added.id))
  workout.swipeHint.dismiss(for: added.id)
  let reopened = model()
  await reopened.load(dayID: day.id, studentID: first)
  if warmupFirst {
    reopened.addExtraSet(exerciseID: exercise)
  } else {
    reopened.addWarmupSet(exerciseID: exercise)
  }
  #expect(reopened.swipeHint.rowID == nil)
  await reopened.load(dayID: day.id, studentID: second)
  let other = try #require(reopened.addWarmupSet(exerciseID: exercise))
  #expect(reopened.swipeHint.claim(for: other))
}

@MainActor
@Test func addingAnExerciseWaitsForAnExplicitAdditionalSetAndChangingDayCancelsPendingHint()
  async throws
{
  let suite = "swipe-hint-\(UUID())"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let plan = StudentAddedTestPlan.unsettledDemo()
  let student = UUID()
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
    logs: InMemoryStudentTrainingLogRepository(), effortDefaults: defaults)
  let day = plan.days[0]
  let exercise = try #require(
    plan.days.flatMap(\.exercises).map(\.exercise).first { candidate in
      !day.exercises.contains { $0.exercise.id == candidate.id }
    })
  await model.load(dayID: day.id, studentID: student)
  model.addStudentExercise(exercise)
  #expect(model.swipeHint.rowID == nil)
  model.addStudentSet(exerciseID: exercise.id)
  let added = try #require(model.currentDrafts?.last)
  #expect(added.isStudentAdded)
  #expect(model.swipeHint.rowID == added.id)
  await model.load(dayID: plan.days[1].id, studentID: student)
  #expect(model.swipeHint.rowID == nil)
  #expect(!model.swipeHint.claim(for: added.id))
  await model.load(dayID: day.id, studentID: student)
  let warmup = try #require(model.addWarmupSet(exerciseID: day.exercises[0].id))
  #expect(model.swipeHint.claim(for: warmup))
}

@MainActor
@Test func leavingASwipedRowRestoresTapToEdit() throws {
  var state = AllDaySwipeDelete.TapState.dragging
  let modifier = AllDaySwipeDeleteModifier(
    enabled: true, rowID: UUID(),
    tapState: Binding(get: { state }, set: { state = $0 }),
    closeRequest: 0, hint: nil, onDelete: { Issue.record("Leaving a row requested deletion") })
  let row = Text("Row").modifier(modifier)
  try row.inspect().modifier(AllDaySwipeDeleteModifier.self).zStack().callOnDisappear()
  #expect(state == .idle)
}

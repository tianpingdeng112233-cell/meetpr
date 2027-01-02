import CoreModels
import Foundation

/// Adds execution rows without changing the coach's prescription.
enum StudentAddedRows {
  static let limit = 10

  static func extra(
    exercise: StudentPlanExercise, drafts: [TodayWorkoutSetRowDraft], copyLastVisible: Bool = false
  ) -> TodayWorkoutSetRowDraft? {
    let rows = drafts.filter { $0.planExerciseID == exercise.id }
    guard rows.count(where: { $0.isExtra && !$0.isWarmup }) < limit else { return nil }
    let formal = rows.filter { !$0.isWarmup }
    let previous =
      copyLastVisible
      ? formal.max { $0.prescribed.setIndex < $1.prescribed.setIndex }
      : formal.filter { $0.hasSavedRecord && !$0.needsTrainingResult }
        .max { ($0.recordedAt ?? .distantPast) < ($1.recordedAt ?? .distantPast) }
    let last = exercise.prescribedSets.last
    let index = max(
      exercise.prescribedSets.count, (rows.map(\.prescribed.setIndex).max() ?? -1) + 1)
    let type = exercise.setType(at: index)
    return makeExtra(
      exercise: exercise,
      set: PrescribedSet(id: UUID(), setIndex: index, setType: type.isFailure ? type : .working),
      weight: previous?.actualWeight ?? last?.weightKg,
      reps: type.isFailure ? nil : previous?.actualReps ?? last?.reps ?? last?.repsMax)
  }

  static func restoredExtras(
    exercise: StudentPlanExercise, logs: [StudentSetLog]
  ) -> [TodayWorkoutSetRowDraft] {
    logs.filter {
      $0.planExerciseID == exercise.id && $0.setIndex >= exercise.prescribedSets.count
    }.sorted { $0.setIndex < $1.setIndex }.map { log in
      let type = exercise.setType(at: log.setIndex, warmup: log.isWarmup)
      let set = PrescribedSet(
        id: log.id, setIndex: log.setIndex, setType: type.isFailure ? type : .working)
      var draft = makeExtra(
        exercise: exercise, set: set, weight: log.weightKg, reps: set.initialReps(log))
      draft.isWarmup = log.isWarmup
      draft.actualRPE = log.rpe
      draft.actualRIR = log.actualRIR
      draft.applyPersistResult(log, completed: log.completed, failed: log.failed)
      return draft
    }
  }

  private static func makeExtra(
    exercise: StudentPlanExercise, set: PrescribedSet, weight: Decimal?, reps: Int?
  ) -> TodayWorkoutSetRowDraft {
    var draft = TodayWorkoutSetRowDraft(
      id: set.id, planExerciseID: exercise.id, exerciseID: exercise.exercise.id,
      exerciseName: exercise.exercise.name, exerciseNameEn: exercise.exercise.nameEn,
      isCatalogExercise: exercise.exercise.createdByCoachID == nil,
      isAccessory: exercise.exercise.isAccessory,
      isMainLift: exercise.exercise.exerciseType == .mainLift,
      planExerciseSortOrder: exercise.sequenceIndex, prescribed: set,
      actualWeight: weight, actualReps: reps)
    draft.isExtra = true
    draft.allDayOriginalWeight = weight
    return draft
  }
}

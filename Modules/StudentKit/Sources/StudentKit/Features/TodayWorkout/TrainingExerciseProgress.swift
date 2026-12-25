import CoreModels
import Foundation

/// Display-only partition. Assumed history never advances the recording hero.
struct TrainingExerciseProgress: Equatable, Sendable {
  let completed: [TodayWorkoutPresentation.Exercise]
  let active: TodayWorkoutPresentation.Exercise?
  let remaining: [TodayWorkoutPresentation.Exercise]

  init(exercises: [TodayWorkoutPresentation.Exercise]) {
    let ordered = exercises.sorted { $0.stableIndex < $1.stableIndex }
    let completed = ordered.filter {
      !$0.rows.isEmpty && $0.rows.allSatisfy { !$0.draft.needsTrainingResult || $0.draft.isExtra }
    }
    let unfinished = ordered.filter { exercise in !completed.contains { $0.id == exercise.id } }
    let active = unfinished.first {
      $0.rows.contains { $0.draft.needsTrainingResult && !$0.draft.isExtra }
    }
    self.completed = completed
    self.active = active
    self.remaining = unfinished.filter { $0.id != active?.id }
  }
}

extension TodayWorkoutViewModel.SetRowDraft {
  var needsTrainingResult: Bool {
    TrainingSetProgress.needsResult(
      filledBy: filledBy, assumed: assumed, completed: completed, failed: failed)
  }

  func changesResult(completed: Bool, failed: Bool) -> Bool {
    (completed || failed) && (needsTrainingResult || self.failed != failed)
  }
}

extension StudentSetLog {
  var needsTrainingResult: Bool {
    TrainingSetProgress.needsResult(
      filledBy: filledBy, assumed: assumed, completed: completed, failed: failed)
  }
}

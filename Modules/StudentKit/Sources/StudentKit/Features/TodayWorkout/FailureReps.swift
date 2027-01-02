import CoreModels
import Foundation

extension PrescribedSet {
  var isFailure: Bool { setType.isFailure }
  var usesPercentageIntensity: Bool {
    if case .percentage = intensity { return true }
    return false
  }
  func initialReps(_ log: StudentSetLog? = nil) -> Int? {
    guard isFailure else { return log?.reps ?? reps ?? repsMax }
    return log.flatMap { restoredReps($0.reps, recorded: $0.completed || $0.failed) }
  }
  /// An unfinished single is the old placeholder. A recorded one is only hidden on screen.
  func restoredReps(_ count: Int?, recorded: Bool) -> Int? {
    isFailure && count == 1 && !recorded ? nil : keptReps(count)
  }
  /// Zero means blank. A recorded single keeps its value, so history and statistics stay true.
  func keptReps(_ count: Int?) -> Int? {
    isFailure && count == 0 ? nil : count
  }
}

extension TodayWorkoutSetRowDraft {
  var canCycleResult: Bool {
    !isStudentAdded && !isWarmup && (!isExtra || prescribed.isFailure)
  }

  var enteredReps: Int? { prescribed.setType.enteredReps(actualReps) }
  var logReps: Int {
    actualReps ?? (prescribed.isFailure ? 0 : prescribed.reps ?? prescribed.repsMax ?? 0)
  }
  var repsText: String {
    enteredReps.map(String.init)
      ?? (prescribed.isFailure ? StudentStrings.localized(.loadTypeFailure) : "—")
  }
}

struct FailureSlot: Hashable {
  let exercise: UUID
  let index: Int
}

/// What a saved set still owes the e1RM and PR history.
struct SavedSetResult {
  var previous: StudentSetLog?
  let log: StudentSetLog
  let draft: TodayWorkoutSetRowDraft
  let family: LiftFamily?
  let registeredOneRMKg: Decimal?
  let previouslyCompleted: Bool
  let occurredAt: Date?
}

import CoreModels
import Foundation

/// Tunable e1RM aggregation, anomaly, and PR policy parameters (spec 050 §§1–5).
/// Keep these values centralized so a future algorithm engine can replace
/// them without hunting through recording and presentation code.
enum E1RMPolicy {
  static let maximumEligibleReps = 10
  /// Deadlifts count through six reps. The measured-weight PR has no rep limit.
  static let maximumEligibleDeadliftReps = 6

  static let rollingWindowDays = 28
  static let rollingWindow = TimeInterval(rollingWindowDays * 24 * 60 * 60)

  /// Largest jump over the trusted running best that remains a normal point.
  static let softJump = 0.10
  /// Above this jump, Phase 2 will ask the student to confirm the entry.
  static let hardJump = 0.18

  static func anomalyVerdict(
    newE1RMKg: Double,
    previousBestKg: Double?
  ) -> E1RMAnomalyClassifier.Verdict {
    E1RMAnomalyClassifier.classify(
      newE1RMKg: newE1RMKg,
      priorNormalBestKg: previousBestKg,
      softJump: softJump,
      hardJump: hardJump
    )
  }
}

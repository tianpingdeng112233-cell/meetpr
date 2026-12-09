import Foundation

/// A displayed prescription override sent in the completion transaction.
public struct DayCompletionFill: Codable, Equatable, Sendable {
  public let planExerciseID: UUID
  public let setIndex: Int
  public let weightKg: String?
  public let reps: Int
  public let rpe: String?

  public init(planExerciseID: UUID, setIndex: Int, weightKg: Decimal?, reps: Int, rpe: Decimal?) {
    self.planExerciseID = planExerciseID
    self.setIndex = setIndex
    self.weightKg = weightKg.map { NSDecimalNumber(decimal: $0).stringValue }
    self.reps = reps
    self.rpe = rpe.map { NSDecimalNumber(decimal: $0).stringValue }
  }

  private enum CodingKeys: String, CodingKey {
    case planExerciseID = "planExerciseId"
    case setIndex, weightKg, reps, rpe
  }

  public func encode(to encoder: Encoder) throws {
    var values = encoder.container(keyedBy: CodingKeys.self)
    try values.encode(planExerciseID, forKey: .planExerciseID)
    try values.encode(setIndex, forKey: .setIndex)
    try values.encode(weightKg, forKey: .weightKg)
    try values.encode(reps, forKey: .reps)
    try values.encodeIfPresent(rpe, forKey: .rpe)
  }
}

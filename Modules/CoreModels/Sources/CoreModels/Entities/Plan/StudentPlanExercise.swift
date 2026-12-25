import Foundation

public struct StudentPlanExercise: Codable, Hashable, Sendable, Identifiable {
  public let id: UUID
  public let rowKey: UUID?
  public let exercise: Exercise
  public let sequenceIndex: Int
  public let prescribedSets: [PrescribedSet]
  /// Exercise-level coach note (backend `plan_exercises.notes`) — the free-text
  /// 备注 the coach writes in the web plan editor. `nil` for pre-existing
  /// cached projections and unannotated exercises.
  public let notes: String?
  public let tempo: ExerciseTempo?

  public init(
    id: UUID,
    rowKey: UUID? = nil,
    exercise: Exercise,
    sequenceIndex: Int,
    prescribedSets: [PrescribedSet],
    notes: String? = nil,
    tempo: ExerciseTempo? = nil
  ) {
    self.id = id
    self.rowKey = rowKey
    self.exercise = exercise
    self.sequenceIndex = sequenceIndex
    self.prescribedSets = prescribedSets
    self.notes = notes
    self.tempo = tempo
  }
}

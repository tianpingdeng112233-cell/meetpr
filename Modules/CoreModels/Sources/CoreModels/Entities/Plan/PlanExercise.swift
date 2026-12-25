import Foundation

public struct PlanExercise: Codable, Hashable, Sendable, Identifiable {
  public let id: UUID
  public let rowKey: UUID?
  public let planDayID: UUID
  public let exerciseID: UUID
  public let isMainLift: Bool
  public let sortOrder: Int
  public let notes: String?
  public let tempo: ExerciseTempo?

  public init(
    id: UUID,
    rowKey: UUID? = nil,
    planDayID: UUID,
    exerciseID: UUID,
    isMainLift: Bool,
    sortOrder: Int,
    notes: String? = nil,
    tempo: ExerciseTempo? = nil
  ) {
    self.id = id
    self.rowKey = rowKey
    self.planDayID = planDayID
    self.exerciseID = exerciseID
    self.isMainLift = isMainLift
    self.sortOrder = sortOrder
    self.notes = notes
    self.tempo = tempo
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case rowKey
    case planDayID = "planDayId"
    case exerciseID = "exerciseId"
    case isMainLift
    case sortOrder
    case notes, tempo
  }
}

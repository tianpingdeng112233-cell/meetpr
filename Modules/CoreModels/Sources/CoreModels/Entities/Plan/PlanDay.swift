import Foundation

public struct PlanDay: Codable, Hashable, Sendable, Identifiable {
  public let id: UUID
  public let planID: UUID
  public let dayOfWeek: Int
  public let weekNumber: Int
  public let sortOrder: Int
  public let coachDate: Date?
  public let shiftedToDate: Date?
  public let completedAt: Date?
  public let actualCompletionDate: String?
  public let completionSource: String?

  public init(
    id: UUID,
    planID: UUID,
    dayOfWeek: Int,
    weekNumber: Int,
    sortOrder: Int,
    coachDate: Date? = nil,
    shiftedToDate: Date? = nil,
    completedAt: Date? = nil,
    actualCompletionDate: String? = nil,
    completionSource: String? = nil
  ) {
    self.id = id
    self.planID = planID
    self.dayOfWeek = dayOfWeek
    self.weekNumber = weekNumber
    self.sortOrder = sortOrder
    self.coachDate = coachDate
    self.shiftedToDate = shiftedToDate
    self.completedAt = completedAt
    self.actualCompletionDate = actualCompletionDate
    self.completionSource = completionSource
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case planID = "planId"
    case dayOfWeek
    case weekNumber
    case sortOrder
    case coachDate, shiftedToDate
    case completedAt
    case actualCompletionDate, completionSource
  }
}

import Foundation

public struct WeekDateOptions: Codable, Hashable, Sendable {
  public let weekNumber: Int
  public let dates: [Date]

  public init(weekNumber: Int, dates: [Date]) {
    self.weekNumber = weekNumber
    self.dates = dates
  }
}

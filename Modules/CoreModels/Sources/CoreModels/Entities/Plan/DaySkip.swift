import Foundation

public struct DaySkip: Codable, Hashable, Sendable, Identifiable {
  public enum Status: String, Codable, Sendable { case pending, approved, declined }

  public let id: UUID
  public var status: Status
  public let reason: String
  public let requestedAt: Date
  public var decidedAt: Date?

  public init(
    id: UUID, status: Status, reason: String, requestedAt: Date, decidedAt: Date? = nil
  ) {
    self.id = id
    self.status = status
    self.reason = reason
    self.requestedAt = requestedAt
    self.decidedAt = decidedAt
  }
}

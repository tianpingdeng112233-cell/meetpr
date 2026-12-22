import Foundation

/// Inclusive bounds for moving student training dates. A missing window disables editing.
public struct TrainingDateWindow: Codable, Hashable, Sendable {
  public let from: Date
  public let end: Date?

  private enum CodingKeys: String, CodingKey {
    case from
    case end = "to"
  }

  public init(from: Date, to end: Date?) {
    self.from = from
    self.end = end
  }
}

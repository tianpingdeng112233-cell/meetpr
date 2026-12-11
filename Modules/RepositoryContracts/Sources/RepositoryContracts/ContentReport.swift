import Foundation

public enum ReportReason: String, CaseIterable, Codable, Sendable {
  case harassment, sexual
  case adFraud = "ad_fraud"
  case illegal, other
}

public struct ReportItem: Hashable, Codable, Sendable {
  public enum Kind: String, Codable, Sendable { case message, feedback }
  public let kind: Kind
  public let id: UUID

  public init(kind: Kind, id: UUID) {
    self.kind = kind
    self.id = id
  }
}

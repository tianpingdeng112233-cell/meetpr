import Foundation

public struct InjuryConsent: Codable, Hashable, Sendable {
  public enum Status: String, Codable, Sendable {
    case none, granted, pending
  }

  public enum Removal: String, Sendable {
    case withdraw, reject
  }

  public static let currentNoticeVersion = "v2.2"

  public let status: Status
  public let grantedAt: Date?
  public let noticeVersion: String?

  public init(status: Status, grantedAt: Date? = nil, noticeVersion: String? = nil) {
    self.status = status
    self.grantedAt = grantedAt
    self.noticeVersion = noticeVersion
  }
}

import Foundation

public enum UserRole: String, Codable, Hashable, Sendable, CaseIterable {
  case coach = "coach"
  case coachedStudent = "coached_student"
  case selfTrainStudent = "self_train_student"
  case unknown

  public init(from decoder: Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    self = Self(rawValue: value) ?? .unknown
  }
}

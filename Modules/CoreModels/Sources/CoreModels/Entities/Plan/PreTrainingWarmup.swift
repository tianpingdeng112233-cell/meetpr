import Foundation

/// One routine per training day. These movements are never prescribed sets.
public struct PreTrainingWarmup: Codable, Hashable, Sendable {
  public struct Movement: Codable, Hashable, Sendable {
    public let exerciseID: UUID?
    public let name: String
    public let nameEn: String?
    public let isCatalog: Bool
    public let volume: String?
    public let note: String?

    public init(
      _ name: String, volume: String? = nil, note: String? = nil,
      exerciseID: UUID? = nil, nameEn: String? = nil, isCatalog: Bool = false
    ) {
      self.exerciseID = exerciseID
      self.name = name
      self.nameEn = nameEn
      self.isCatalog = isCatalog
      self.volume = volume
      self.note = note
    }
  }

  public struct Section: Codable, Hashable, Sendable {
    public let title: String
    public let exercises: [Movement]

    public init(_ title: String, exercises: [Movement]) {
      self.title = title
      self.exercises = exercises
    }
  }

  public let sections: [Section]
  public var doneAt: Date?
  public var isEmpty: Bool { sections.allSatisfy { $0.exercises.isEmpty } }
  public var count: Int { sections.reduce(0) { $0 + $1.exercises.count } }

  public init(sections: [Section], doneAt: Date? = nil) {
    self.sections = sections
    self.doneAt = doneAt
  }
}

extension PreTrainingWarmup.Movement {
  private enum CodingKeys: String, CodingKey {
    case exerciseID = "exerciseId"
    case name, nameEn, isCatalog, volume, note
  }
}

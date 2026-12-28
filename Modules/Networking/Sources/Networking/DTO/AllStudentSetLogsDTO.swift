import CoreModels
import Foundation

/// Opt-in mixed response. Existing plan-only readers keep their nonoptional slot identity.
public struct AllStudentSetLogsDTO: Decodable, Sendable {
  /// Imported or detached sets have no plan slot and cannot become share
  /// candidates. Preserve only their day and outcome for the comparison.
  public struct Unassigned: Decodable, Sendable {
    public let id: UUID
    public let studentID: UUID?
    public let completed: Bool
    public let failed: Bool?
    public let assumed: Bool?
    public let loggedAt: Date
    public let loggedDate: String?
  }

  public let unassigned: [Unassigned]
  public let planned: [SetLogDTO]
  public let added: [StudentAddedSetLog]

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: Keys.self)
    var rows = try container.nestedUnkeyedContainer(forKey: .logs)
    var planned: [SetLogDTO] = []
    var added: [StudentAddedSetLog] = []
    var unassigned: [Unassigned] = []
    while !rows.isAtEnd {
      let row = try rows.superDecoder()
      let identity = try row.container(keyedBy: Keys.self)
      if try identity.decodeIfPresent(Bool.self, forKey: .adhoc) == true {
        added.append(try StudentAddedSetLog(from: row))
      } else if try identity.decodeNil(forKey: .planExerciseID) {
        unassigned.append(try Unassigned(from: row))
      } else {
        planned.append(try SetLogDTO(from: row))
      }
    }
    self.unassigned = unassigned
    self.planned = planned
    self.added = added
  }

  private enum Keys: String, CodingKey {
    case logs, adhoc
    case planExerciseID = "planExerciseId"
  }
}

extension AllStudentSetLogsDTO.Unassigned {
  private enum CodingKeys: String, CodingKey {
    case id, completed, failed, assumed, loggedAt, loggedDate
    case studentID = "studentId"
  }
}

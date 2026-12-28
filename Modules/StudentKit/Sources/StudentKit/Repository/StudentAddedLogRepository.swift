import CoreModels
import Foundation
import RepositoryContracts

/// Student-only execution capability; plan-only repository consumers retain their original contract.
public protocol StudentAddedLogRepository: StudentTrainingLogRepository {
  func fetchAllLogs(studentID: UUID, in range: ClosedRange<Date>) async throws -> StudentWorkoutLogs
  func fetchHistoryLogs(studentID: UUID, in range: ClosedRange<Date>) async throws
    -> StudentWorkoutLogs
  func recordAddedSet(_ log: StudentAddedSetLog) async throws -> StudentAddedSetLog
  func deleteAddedSet(id: UUID, studentID: UUID, videoID: UUID?) async throws
}

extension StudentAddedLogRepository {
  public func fetchHistoryLogs(studentID: UUID, in range: ClosedRange<Date>) async throws
    -> StudentWorkoutLogs
  {
    try await fetchAllLogs(studentID: studentID, in: range)
  }
}

public struct StudentWorkoutLogs: Sendable {
  public internal(set) var planned: [StudentSetLog]
  public internal(set) var added: [StudentAddedSetLog]
  public let isAuthoritative: Bool
  public let isCompleteLedger: Bool
  /// Only a successful full query can decide this, before merging local changes.
  var trainingBeforeIntro: Bool?

  public init(
    planned: [StudentSetLog], added: [StudentAddedSetLog],
    isAuthoritative: Bool = true, isCompleteLedger: Bool = false
  ) {
    self.planned = planned
    self.added = added
    self.isAuthoritative = isAuthoritative
    self.isCompleteLedger = isCompleteLedger
  }
}

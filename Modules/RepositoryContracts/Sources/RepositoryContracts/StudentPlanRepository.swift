import CoreModels
import Foundation

public enum PlanDayCompletionError: Error, Equatable, Sendable {
  case planNotActive
  case notPlanStudent
  case notLatestCompletion
  case undoWindowPassed
  case unavailable

  public init?(machineCode: String?) {
    switch machineCode {
    case "PLAN_NOT_ACTIVE": self = .planNotActive
    case "NOT_PLAN_STUDENT": self = .notPlanStudent
    case "NOT_LATEST_COMPLETION": self = .notLatestCompletion
    case "UNDO_WINDOW_PASSED": self = .undoWindowPassed
    default: return nil
    }
  }

  public var localizedMessage: String {
    switch self {
    case .notLatestCompletion: RepositoryStrings.onlyLatestDayCanBeUndone
    case .undoWindowPassed: RepositoryStrings.completionCanOnlyBeUndoneToday
    case .planNotActive: RepositoryStrings.planIsNoLongerCurrent
    case .notPlanStudent: RepositoryStrings.dayCannotBeModified
    case .unavailable: RepositoryStrings.operationUnavailable
    }
  }
}

public struct PlanDayCompletion: Equatable, Sendable {
  public let id: UUID
  public let dayID: UUID
  public let studentID: UUID
  public let source: String
  public let actualCompletionDate: String?
  public let completedAt: Date

  public init(
    id: UUID, dayID: UUID, studentID: UUID, source: String, completedAt: Date,
    actualCompletionDate: String? = nil
  ) {
    self.id = id
    self.dayID = dayID
    self.studentID = studentID
    self.source = source
    self.completedAt = completedAt
    self.actualCompletionDate = actualCompletionDate
  }
}

/// Access to the student's current published plan and sequence completion mutations.
/// `studentID` is the current user's; the UI layer reads it from Session and passes it in.
public protocol StudentPlanRepository: Sendable {
  func completeWarmup(id: UUID, studentID: UUID) async throws -> PreTrainingWarmup
  /// Rebuilding a day invalidates its ID. A cached plan cannot resolve its successor.
  func freshWarmupPlan(id: UUID, studentID: UUID) async throws -> StudentPlanView?
  func weightSuggestions(studentID: UUID, dayID: UUID) async throws -> [SetWeightSuggestionRecord]
  func fetchPlan(id: UUID, studentID: UUID) async throws -> StudentPlanView?
  /// Resolves an existing day's owner without selecting a different current cycle.
  func fetchPlan(containing dayID: UUID, studentID: UUID) async throws -> StudentPlanView?
  func fetchPlanHandoff(studentID: UUID) async throws -> StudentPlanHandoff?
  func fetchCurrentPlan(studentID: UUID) async throws -> StudentPlanView?
  /// Bypasses stale-while-revalidate cache when completion may have changed.
  func refreshCurrentPlan(studentID: UUID) async throws -> StudentPlanView?
  func fetchDay(studentID: UUID, dayID: UUID) async throws -> StudentPlanDay?
  /// All days in the current cycle; the UI groups them by week.
  func fetchCycleDays(studentID: UUID) async throws -> [StudentPlanDay]
  @discardableResult
  func completeDay(id: UUID, studentID: UUID) async throws -> PlanDayCompletion
  @discardableResult
  func completeDay(id: UUID, studentID: UUID, actualCompletionDate: String?) async throws
    -> PlanDayCompletion
  func completeDay(
    id: UUID, studentID: UUID, actualCompletionDate: String?, fill: [DayCompletionFill]?
  ) async throws -> PlanDayCompletion
  func undoDayCompletion(id: UUID, studentID: UUID) async throws
}

extension StudentPlanRepository {
  public func completeWarmup(id: UUID, studentID: UUID) async throws -> PreTrainingWarmup {
    throw PlanDayCompletionError.unavailable
  }

  public func freshWarmupPlan(id: UUID, studentID: UUID) async throws -> StudentPlanView? {
    try await fetchPlan(id: id, studentID: studentID)
  }

  public func fetchPlan(containing dayID: UUID, studentID: UUID) async throws -> StudentPlanView? {
    let plan = try await fetchCurrentPlan(studentID: studentID)
    return plan?.days.contains { $0.id == dayID } == true ? plan : nil
  }

  public func fetchPlanHandoff(studentID: UUID) async throws -> StudentPlanHandoff? {
    try await fetchCurrentPlan(studentID: studentID)?.handoff
  }

  public func weightSuggestions(studentID: UUID, dayID: UUID) async throws
    -> [SetWeightSuggestionRecord]
  {
    []
  }

  public func fetchPlan(id: UUID, studentID: UUID) async throws -> StudentPlanView? {
    guard let plan = try await refreshCurrentPlan(studentID: studentID), plan.cycleID == id else {
      return nil
    }
    return plan
  }

  public func refreshCurrentPlan(studentID: UUID) async throws -> StudentPlanView? {
    try await fetchCurrentPlan(studentID: studentID)
  }

  public func fetchDay(studentID: UUID, dayID: UUID) async throws -> StudentPlanDay? {
    try await fetchCurrentPlan(studentID: studentID)?.days.first { $0.id == dayID }
  }

  /// Compatibility lookup for non-sequence consumers. Student navigation must use `dayID`.
  public func fetchDay(studentID: UUID, date: Date) async throws -> StudentPlanDay? {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
    return try await fetchCurrentPlan(studentID: studentID)?.days.first {
      calendar.isDate($0.scheduledDate, inSameDayAs: date)
    }
  }

  @discardableResult
  public func completeDay(id: UUID, studentID: UUID) async throws -> PlanDayCompletion {
    throw PlanDayCompletionError.unavailable
  }

  public func completeDay(id: UUID, studentID: UUID, actualCompletionDate: String?) async throws
    -> PlanDayCompletion
  {
    guard actualCompletionDate == nil else { throw PlanDayCompletionError.unavailable }
    return try await completeDay(id: id, studentID: studentID)
  }

  public func completeDay(
    id: UUID, studentID: UUID, actualCompletionDate: String?, fill: [DayCompletionFill]?
  ) async throws -> PlanDayCompletion {
    try await completeDay(id: id, studentID: studentID, actualCompletionDate: actualCompletionDate)
  }

  public func undoDayCompletion(id: UUID, studentID: UUID) async throws {
    throw PlanDayCompletionError.unavailable
  }
}

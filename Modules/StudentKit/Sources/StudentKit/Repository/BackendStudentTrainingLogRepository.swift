import CoreModels
import Foundation
import Networking
import RepositoryContracts

public actor BackendStudentTrainingLogRepository: StudentTrainingLogRepository {
  private let api: APIClient
  private let session: any SessionStateReader
  private let cache: TrainingLogCache

  public init(
    api: APIClient,
    session: any SessionStateReader,
    cache: TrainingLogCache = .shared
  ) {
    self.api = api
    self.session = session
    self.cache = cache
  }

  @discardableResult
  public func recordSet(_ log: StudentSetLog) async throws -> StudentSetLog {
    let token = try await session.accessToken()
    let response = try await api.logSet(
      CreateSetLogRequestDTO(
        planExerciseID: log.planExerciseID,
        setIndex: log.setIndex,
        weightKg: log.weightKg,
        reps: log.reps,
        rpe: log.rpe, actualRIR: log.actualRIR,
        completed: log.completed,
        loggedDate: log.loggedDate,
        failed: log.failed,
        isWarmup: log.isWarmup
      ),
      accessToken: token
    )
    // The backend upserts by slot and owns the canonical id — everything
    // downstream (video set_log_id, e1RM points) must reference it.
    return StudentSetLog(
      id: response.id,
      studentID: log.studentID,
      planExerciseID: log.planExerciseID,
      exerciseID: log.exerciseID,
      setIndex: log.setIndex,
      // Only quick-log (spec 081) sends `loggedDate`; that path owns the
      // timestamp (local noon of the chosen day). Live sets take the server's.
      loggedAt: log.loggedDate == nil ? response.loggedAt : log.loggedAt,
      planDayNumber: log.planDayNumber, planWeekNumber: log.planWeekNumber,
      planSessionID: log.planSessionID, loggedDate: log.loggedDate,
      weightKg: log.weightKg,
      reps: log.reps, toFailure: log.toFailure,
      rpe: log.rpe, actualRIR: log.actualRIR,
      coachRPE: log.coachRPE,
      completed: log.completed,
      failed: log.failed,
      isWarmup: log.isWarmup,
      assumed: false
    )
  }

  public func fetchLogs(
    studentID: UUID,
    in dateRange: ClosedRange<Date>
  ) async throws -> [StudentSetLog] {
    let from = WireFormatting.dateOnlyString(from: dateRange.lowerBound)
    let endDate = WireFormatting.exclusiveEndDateOnlyString(closedUpperBound: dateRange.upperBound)
    let token = try await session.accessToken()

    do {
      let response = try await api.studentSetLogs(
        studentID: studentID,
        from: from,
        endDate: endDate,
        accessToken: token
      )
      let logs = response.logs.map { $0.toDomain() }.sorted { $0.loggedAt < $1.loggedAt }
      try await cache.save(logs: logs, studentID: studentID, from: from, endDate: endDate)
      return logs
    } catch {
      if let cached = await cache.loadLogs(studentID: studentID, from: from, endDate: endDate) {
        return cached
      }
      throw error
    }
  }

  public func fetchLogsForExercise(
    studentID: UUID,
    planExerciseID: UUID
  ) async throws -> [StudentSetLog] {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? calendar.timeZone
    let now = Date()
    let from = calendar.date(byAdding: .year, value: -5, to: now) ?? now
    let logs = try await fetchLogs(studentID: studentID, in: from...now)
    return
      logs
      .filter { $0.planExerciseID == planExerciseID }
      .sorted { $0.setIndex < $1.setIndex }
  }
}

extension BackendStudentTrainingLogRepository: StudentAddedLogRepository {
  public func fetchAllLogs(
    studentID: UUID, in range: ClosedRange<Date>
  ) async throws -> StudentWorkoutLogs {
    try await fetchLedger(studentID: studentID, in: range, fallback: .exact)
  }

  public func fetchPlanLogs(
    studentID: UUID, in range: ClosedRange<Date>
  ) async throws -> StudentWorkoutLogs {
    try await fetchLedger(studentID: studentID, in: range, fallback: .plan)
  }

  private enum LedgerFallback { case none, exact, plan }

  private func fetchLedger(
    studentID: UUID, in range: ClosedRange<Date>, fallback: LedgerFallback
  ) async throws -> StudentWorkoutLogs {
    let from = WireFormatting.dateOnlyString(from: range.lowerBound)
    let endDate = WireFormatting.exclusiveEndDateOnlyString(closedUpperBound: range.upperBound)
    var result: StudentWorkoutLogs
    var requested = false
    do {
      let token = try await session.accessToken()
      try await requireCurrentStudent(studentID)
      let started = await cache.beginAddedSnapshot()
      requested = true
      let response = try await api.allStudentSetLogs(
        studentID: studentID, from: from, endDate: endDate, accessToken: token)
      let planned = response.planned.map { $0.toDomain() }
      let saved: Void? = try? await cache.save(
        logs: planned, studentID: studentID, from: from, endDate: endDate)
      let added = await cache.saveAddedLogs(
        response.added, studentID: studentID, days: from..<endDate, started: started)
      // The server answered. Failing to store self-added sets must not hold up the sync queue.
      result = StudentWorkoutLogs(
        planned: planned, added: added, isAuthoritative: saved != nil,
        isCompleteLedger: saved != nil && range.lowerBound <= Date(timeIntervalSince1970: 0))
    } catch {
      try Task.checkCancellation()
      // Without the planned rows every recorded set would look undone.
      guard fallback != .none, Self.canUseSnapshot(after: error, requested: requested) else {
        throw error
      }
      if fallback == .plan {
        try await requireCurrentStudent(studentID)
        try Task.checkCancellation()
      }
      var rows = await cache.loadLogs(studentID: studentID, from: from, endDate: endDate)
      if rows == nil, fallback == .plan, (error as? URLError)?.isConnectivityFailure == true {
        try Task.checkCancellation()
        rows = await cache.loadEarlierPlanLogs(studentID: studentID, from: from, endDate: endDate)
      }
      guard let planned = rows, planned.allSatisfy({ $0.studentID == studentID }) else {
        throw error
      }
      let added = try await cache.loadAddedLogs(studentID: studentID, days: from..<endDate)
      result = StudentWorkoutLogs(planned: planned, added: added, isAuthoritative: false)
    }
    try await requireCurrentStudent(studentID)
    try Task.checkCancellation()
    return result
  }

  private static func canUseSnapshot(after error: any Error, requested: Bool) -> Bool {
    guard requested else { return (error as? URLError)?.isConnectivityFailure == true }
    guard !error.isTaskCancellation else { return false }
    switch error {
    case APIError.authInvalid, APIError.accountSuspended, is SessionAuthenticationError:
      return false
    case APIError.httpStatus(let status, _), APIClientError.httpStatus(let status, _):
      return status != 401 && status != 403
    default: return true
    }
  }

  public func fetchHistoryLogs(
    studentID: UUID, in range: ClosedRange<Date>
  ) async throws -> StudentWorkoutLogs {
    do {
      return try await fetchLedger(studentID: studentID, in: range, fallback: .none)
    } catch {
      guard !error.isTaskCancellation else { throw error }
      try await requireCurrentStudent(studentID)
      let from = WireFormatting.dateOnlyString(from: range.lowerBound)
      let end = WireFormatting.exclusiveEndDateOnlyString(closedUpperBound: range.upperBound)
      guard
        let planned = await cache.loadLatestHistory(studentID: studentID, from: from, endDate: end)
      else { throw error }
      let added = try await cache.loadAddedLogs(studentID: studentID, days: from..<end)
      try await requireCurrentStudent(studentID)
      return StudentWorkoutLogs(planned: planned, added: added, isAuthoritative: false)
    }
  }

  public func recordAddedSet(_ log: StudentAddedSetLog) async throws -> StudentAddedSetLog {
    let response = try await api.logStudentAddedSet(
      CreateStudentAddedSetRequestDTO(log: log), accessToken: try await session.accessToken())
    let saved = StudentAddedSetLog(
      id: response.id, studentID: log.studentID, planDayID: log.planDayID,
      exerciseID: log.exerciseID, setIndex: log.setIndex, loggedAt: response.loggedAt,
      planDayNumber: log.planDayNumber, planWeekNumber: log.planWeekNumber,
      planSessionID: log.planSessionID, loggedDate: log.loggedDate,
      weightKg: log.weightKg, reps: log.reps, rpe: log.rpe,
      actualRIR: log.actualRIR,
      coachRPE: log.coachRPE, completed: log.completed, failed: log.failed)
    // The server acknowledged this POST. A cache failure must not trigger another send.
    return await cache.upsertAddedLog(saved, replacing: log.id)
  }

  public func deleteAddedSet(id: UUID, studentID: UUID, videoID: UUID? = nil) async throws {
    let token = try await session.accessToken()
    try await requireCurrentStudent(studentID)
    try await api.deleteStudentAddedSet(id: id, videoID: videoID, accessToken: token)
    // A 404 is idempotent only in the same session. A switched account also receives 404.
    try await requireCurrentStudent(studentID)
    try await cache.removeLog(id: id, studentID: studentID)
  }

  private func requireCurrentStudent(_ studentID: UUID) async throws {
    guard try await session.currentUser().id == studentID else {
      throw SessionStateReaderError.authenticationExpired
    }
  }
}

/// Picker reads the current attachment facts together with the logs. A cached
/// missing attachment is insufficient evidence for a data-only send.
extension BackendStudentTrainingLogRepository: SharingLogReader {
  func sharingLogs(studentID: UUID, range: ClosedRange<Date>) async throws -> SharingLogs {
    let response = try await api.allStudentSetLogs(
      studentID: studentID,
      from: WireFormatting.dateOnlyString(from: range.lowerBound),
      endDate: WireFormatting.exclusiveEndDateOnlyString(closedUpperBound: range.upperBound),
      accessToken: try await session.accessToken())
    var result = SharingLogs(
      rows: response.planned.map { $0.toDomain() }, added: response.added,
      unassigned: response.unassigned)
    for row in response.planned where row.hasVideoSnapshot {
      result.known.insert(row.id)
      result.ready[row.id] = row.readyVideoID
    }
    return result
  }
}

struct SharingLogs: Sendable {
  var rows: [StudentSetLog]
  var added: [StudentAddedSetLog] = []
  var unassigned: [AllStudentSetLogsDTO.Unassigned] = []
  var known = Set<UUID>()
  var ready = [UUID: UUID]()
}

protocol SharingLogReader: Sendable {
  func sharingLogs(studentID: UUID, range: ClosedRange<Date>) async throws -> SharingLogs
}

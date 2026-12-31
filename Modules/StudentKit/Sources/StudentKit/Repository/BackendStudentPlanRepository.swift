import CoreModels
import Foundation
import Networking
import RepositoryContracts

public actor BackendStudentPlanRepository: StudentPlanRepository, ExerciseCatalogReading {
  private let api: APIClient
  private let session: any SessionStateReader
  private let cache: StudentPlanCache
  private let catalogCache: ExerciseCatalogCache
  private var catalog: [UUID: Exercise] = [:]
  private var catalogRefreshTask: Task<[Exercise], any Error>?
  private var dateWrites = WeekDateWrites()
  private var skipWrites = DaySkipWrites()
  private var writeVersion: (dates: Int, skips: Int) {
    (dateWrites.revision, skipWrites.revision)
  }
  private var planRefreshTasks: [UUID: Task<WorkoutPlanLoad, any Error>] = [:]

  public init(
    api: APIClient,
    session: any SessionStateReader,
    cache: StudentPlanCache = StudentPlanCache(),
    catalogCache: ExerciseCatalogCache = ExerciseCatalogCache(),
    calendar: Calendar = .current,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.api = api
    self.session = session
    self.cache = cache
    self.catalogCache = catalogCache
    _ = calendar
    _ = now
  }

  public func completeWarmup(id: UUID, studentID: UUID) async throws -> PreTrainingWarmup {
    let receipt = try await api.completeWarmup(id: id, accessToken: studentToken(for: studentID))
    return receipt.resolvingNames(in: catalog)
  }

  public func freshWarmupPlan(id: UUID, studentID: UUID) async throws -> StudentPlanView? {
    let token = try await studentToken(for: studentID)
    let detail = try await api.plan(id: id, accessToken: token)
    guard detail.plan.id == id, detail.plan.traineeID == studentID,
      detail.plan.status == .published
    else { return nil }
    return StudentPlanProjection.project(
      detail: detail, catalog: try await exerciseCatalog(accessToken: token))
  }

  public func weightSuggestions(studentID: UUID, dayID: UUID) async throws
    -> [SetWeightSuggestionRecord]
  {
    let token = try await session.accessToken()
    return try await api.weightSuggestions(studentID: studentID, dayID: dayID, accessToken: token)
  }

  public func fetchPlan(id: UUID, studentID: UUID) async throws -> StudentPlanView? {
    do {
      return try await freshPlan(id: id, studentID: studentID)
    } catch {
      if error.isTaskCancellation { throw error }
      if error is URLError, let cached = await cache.loadPlan(id: id, studentID: studentID) {
        return cached
      }
      throw error
    }
  }

  func freshPlan(id: UUID, studentID: UUID, matching summary: PlanDTO? = nil) async throws
    -> StudentPlanView?
  {
    let token = try await session.accessToken()
    let revision = writeVersion
    let detail = try await api.plan(id: id, accessToken: token)
    if let summary, !detail.plan.matchesNoticeVersion(summary) { return nil }
    guard detail.plan.traineeID == studentID else { return nil }
    let exercises = try await exerciseCatalog(accessToken: token)
    var plan = StudentPlanProjection.project(detail: detail, catalog: exercises)
    plan.handoff = await cache.loadPlan(studentID: studentID)?.handoff
    return try await cacheProjection(plan, studentID: studentID, since: revision, current: false)
  }

  public func fetchPlan(containing dayID: UUID, studentID: UUID) async throws -> StudentPlanView? {
    if let cached = await cache.loadPlan(containing: dayID, studentID: studentID) {
      return try await fetchPlan(id: cached.cycleID, studentID: studentID)
    }
    guard let current = try await fetchCurrentPlan(studentID: studentID) else { return nil }
    if current.days.contains(where: { $0.id == dayID }) { return current }
    for entry in current.handoff?.plans ?? [] where entry.id != current.cycleID {
      if let plan = try await fetchPlan(id: entry.id, studentID: studentID),
        plan.days.contains(where: { $0.id == dayID })
      {
        return plan
      }
    }
    return nil
  }

  public func fetchCurrentPlan(studentID: UUID) async throws -> StudentPlanView? {
    try await workoutPlan(studentID: studentID, allowCache: true).plan
  }

  func workoutPlan(studentID: UUID, allowCache: Bool) async throws -> WorkoutPlanLoad {
    do {
      return try await refreshCurrentPlanFromBackend(studentID: studentID)
    } catch {
      if allowCache, !error.isTaskCancellation,
        let cached = await cache.loadPlan(studentID: studentID)
      {
        return WorkoutPlanLoad(plan: cached, isFresh: false)
      }
      throw error
    }
  }

  public func refreshCurrentPlan(studentID: UUID) async throws -> StudentPlanView? {
    try await refreshCurrentPlanFromBackend(studentID: studentID).plan
  }

  public func fetchDay(studentID: UUID, dayID: UUID) async throws -> StudentPlanDay? {
    guard let plan = try await fetchPlan(containing: dayID, studentID: studentID) else {
      return nil
    }
    return plan.days.first { $0.id == dayID }
  }

  public func fetchCycleDays(studentID: UUID) async throws -> [StudentPlanDay] {
    guard let plan = try await fetchCurrentPlan(studentID: studentID) else {
      return []
    }
    return StudentPlanSequence.orderedDays(in: plan)
  }

  public func fetchExerciseCatalog() async throws -> [Exercise] {
    let accessToken = try await session.accessToken()
    return try await exerciseCatalog(accessToken: accessToken)
  }

  public func completeDay(id: UUID, studentID: UUID) async throws -> PlanDayCompletion {
    try await completeDay(id: id, studentID: studentID, actualCompletionDate: nil)
  }

  public func completeDay(id: UUID, studentID: UUID, actualCompletionDate: String?) async throws
    -> PlanDayCompletion
  {
    try await completeDay(
      id: id, studentID: studentID, actualCompletionDate: actualCompletionDate, fill: nil)
  }

  public func completeDay(
    id: UUID, studentID: UUID, actualCompletionDate: String?, fill: [DayCompletionFill]?
  ) async throws -> PlanDayCompletion {
    let token = try await session.accessToken()
    do {
      let completion = try await api.completePlanDay(
        id: id, accessToken: token, actualCompletionDate: actualCompletionDate, fill: fill)
      await updateCachedCompletion(
        dayID: id,
        completedAt: completion.completedAt,
        source: completion.source, actualDate: completion.actualCompletionDate,
        studentID: studentID
      )
      return PlanDayCompletion(
        id: completion.id,
        dayID: completion.planDayID,
        studentID: completion.studentID,
        source: completion.source,
        completedAt: completion.completedAt, actualCompletionDate: completion.actualCompletionDate
      )
    } catch {
      throw Self.completionError(from: error)
    }
  }

  public func undoDayCompletion(id: UUID, studentID: UUID) async throws {
    let token = try await session.accessToken()
    do {
      try await api.undoPlanDayCompletion(id: id, accessToken: token)
    } catch {
      if BackendErrorEnvelope.machineCode(from: error) != "NO_COMPLETION_TO_UNDO" {
        throw Self.completionError(from: error)
      }
    }
    await updateCachedCompletion(
      dayID: id,
      completedAt: nil,
      source: nil,
      studentID: studentID
    )
  }
}

extension BackendStudentPlanRepository {
  private func refreshCurrentPlanFromBackend(studentID: UUID) async throws -> WorkoutPlanLoad {
    if let task = planRefreshTasks[studentID] {
      return try await task.value
    }
    let task: Task<WorkoutPlanLoad, any Error> = Task { [weak self] in
      guard let self else { throw CancellationError() }
      return try await self.performPlanRefresh(studentID: studentID)
    }
    planRefreshTasks[studentID] = task
    defer { planRefreshTasks[studentID] = nil }
    return try await task.value
  }

  private func performPlanRefresh(studentID: UUID) async throws -> WorkoutPlanLoad {
    let token = try await session.accessToken()
    let response = try await api.planHandoff(studentID: studentID, accessToken: token)
    let planID = response.currentPlanID
    guard let planID else {
      await cache.removePlan(studentID: studentID)
      return WorkoutPlanLoad(plan: nil)
    }

    let revision = writeVersion
    let detail = try await api.plan(id: planID, accessToken: token)
    let exercises = try await exerciseCatalog(accessToken: token)
    var projection = StudentPlanProjection.project(detail: detail, catalog: exercises)
    projection.handoff = response.handoff
    let current = try await cacheProjection(
      projection, studentID: studentID, since: revision, current: true)
    let publications = Dictionary(
      response.plans.map { ($0.plan.id, $0.plan) }, uniquingKeysWith: { first, _ in first })
    return WorkoutPlanLoad(
      plan: current, isFresh: publications[planID].map(detail.plan.matchesNoticeVersion) == true,
      publications: publications)
  }

  private func exerciseCatalog(accessToken: String) async throws -> [Exercise] {
    if !catalog.isEmpty {
      return Array(catalog.values)
    }
    if let catalogRefreshTask {
      return try await catalogRefreshTask.value
    }
    let task: Task<[Exercise], any Error> = Task { [weak self] in
      guard let self else { return [] }
      return try await self.loadExerciseCatalog(accessToken: accessToken)
    }
    catalogRefreshTask = task
    defer { catalogRefreshTask = nil }
    let exercises = try await task.value
    catalog = Dictionary(
      exercises.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
    return exercises
  }

  private func loadExerciseCatalog(accessToken: String) async throws -> [Exercise] {
    let cached = await catalogCache.load()
    let response: APIResponse
    do {
      response = try await api.exerciseCatalogResponse(
        ifNoneMatch: cached?.etag, accessToken: accessToken)
    } catch let error as URLError {
      guard !error.isTaskCancellation, let cached else { throw error }
      return cached.exercises
    }
    let exercises: [Exercise]
    if response.statusCode == 304, let cached {
      exercises = cached.exercises
    } else {
      let decoded = try MeetPRCodec.decoder.decode(
        ExercisesResponseDTO.self,
        from: response.data
      )
      exercises = decoded.exercises
      try await catalogCache.save(
        exercises: exercises,
        etag: response.headerValue(for: "ETag")
      )
    }
    return exercises
  }

  private func updateCachedCompletion(
    dayID: UUID,
    completedAt: Date?,
    source: String?, actualDate: String? = nil,
    studentID: UUID
  ) async {
    guard let plan = await cache.loadPlan(studentID: studentID) else { return }
    let updatedDays = plan.days.map { day in
      guard day.id == dayID else { return day }
      return day.replacingCompletion(
        completedAt: completedAt, source: source, actualDate: actualDate)
    }
    let updated = StudentPlanView(
      cycleID: plan.cycleID,
      dateWindow: plan.dateWindow,
      handoff: plan.handoff,
      daySkipEnabled: plan.daySkipEnabled,
      actualCompletionDateEnabled: plan.actualCompletionDateEnabled,
      weekIndex: plan.weekIndex,
      startDate: plan.startDate,
      endDate: plan.endDate,
      planKind: plan.planKind,
      publishedAt: plan.publishedAt,
      totalShiftDays: plan.totalShiftDays,
      latestShiftCreatedAt: plan.latestShiftCreatedAt,
      days: updatedDays
    )
    try? await cache.save(plan: updated, studentID: studentID)
  }

  private static func completionError(from error: any Error) -> any Error {
    PlanDayCompletionError(machineCode: BackendErrorEnvelope.machineCode(from: error)) ?? error
  }

}

extension BackendStudentPlanRepository: WeekDateRepository {
  private func cacheProjection(
    _ plan: StudentPlanView, studentID: UUID, since revision: (dates: Int, skips: Int),
    current: Bool
  ) async throws -> StudentPlanView {
    var result = plan
    var applied = revision
    repeat {
      result = dateWrites.applying(to: result, since: applied.dates)
      result = skipWrites.applying(to: result, student: studentID, since: applied.skips)
      applied = writeVersion
      if current {
        try await cache.save(plan: result, studentID: studentID)
      } else {
        try await cache.saveSnapshot(plan: result, studentID: studentID)
      }
    } while applied != writeVersion
    return result
  }

  private func studentToken(for studentID: UUID) async throws -> String {
    let token = try await session.accessToken()
    guard try await session.currentUser().id == studentID else { throw APIError.authInvalid }
    return token
  }

  func saveTrainingDates(_ batch: WeekDateBatch, studentID: UUID) async throws -> WeekDateResponse {
    let result = try await api.updateTrainingDates(
      planID: batch.planID,
      days: batch.changes.map { .init(dayID: $0.dayID, from: $0.from, to: $0.target) },
      accessToken: studentToken(for: studentID))
    dateWrites.record(result, for: batch.planID)
    if let plan = await cache.loadPlan(studentID: studentID), plan.cycleID == batch.planID {
      try? await cache.save(plan: result.applying(to: plan), studentID: studentID)
    }
    return result
  }

}

extension BackendStudentPlanRepository: UpdateNotesRepository {
  func seenUpdateNumber(studentID: UUID) async throws -> Int {
    try await api.seenUpdateNumber(accessToken: studentToken(for: studentID))
  }

  func markUpdateSeen(_ number: Int, studentID: UUID) async throws {
    try await api.markUpdateSeen(number, accessToken: studentToken(for: studentID))
  }

  func hasTraining(studentID: UUID, before today: String) async throws -> Bool {
    try await api.hasEarlierTraining(
      studentID: studentID, today: today, token: studentToken(for: studentID))
  }
}

extension PlanDTO {
  fileprivate func matchesNoticeVersion(_ summary: PlanDTO) -> Bool {
    id == summary.id && traineeID == summary.traineeID && coachID == summary.coachID
      && status == .published && publishedAt == summary.publishedAt
      && updatedAt == summary.updatedAt
  }
}

extension BackendStudentPlanRepository: DaySkipRepository {
  func requestSkip(dayID: UUID, studentID: UUID, clientID: UUID, reason: String)
    async throws -> DaySkip?
  {
    let skip = try await api.requestDaySkip(
      dayID: dayID, clientID: clientID, reason: reason, accessToken: studentToken(for: studentID))
    await cacheSkip(skip, dayID: dayID, studentID: studentID)
    return skip
  }

  func removeSkip(dayID: UUID, studentID: UUID) async throws {
    try await api.removeDaySkip(dayID: dayID, accessToken: studentToken(for: studentID))
    await cacheSkip(nil, dayID: dayID, studentID: studentID)
  }

  private func cacheSkip(_ skip: DaySkip?, dayID: UUID, studentID: UUID) async {
    let revision = writeVersion
    skipWrites.record(skip, dayID: dayID, student: studentID)
    guard let plan = await cache.loadPlan(containing: dayID, studentID: studentID) else { return }
    let current = await cache.loadPlan(studentID: studentID)?.cycleID == plan.cycleID
    _ = try? await cacheProjection(
      plan, studentID: studentID, since: revision, current: current)
  }
}

import CoreModels
import Foundation
import Networking
import RepositoryContracts

public actor InMemoryStudentPlanRepository: StudentPlanRepository {
  private static let completionUndoWindow: TimeInterval = 7 * 24 * 3600
  nonisolated let demoDaySkip: Bool
  nonisolated let showsUpdateNotes: Bool
  nonisolated let demoSeenUpdate: Int
  private let store: any StudentPlanStore
  private let now: @Sendable () -> Date

  public init(
    store: any StudentPlanStore,
    calendar _: Calendar? = nil,
    showsUpdateNotes: Bool = false, demoSeenUpdate: Int = 0,
    demoDaySkip: Bool = false,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.demoDaySkip = demoDaySkip
    self.showsUpdateNotes = showsUpdateNotes
    self.demoSeenUpdate = demoSeenUpdate
    self.store = store
    self.now = now
  }

  public func fetchCurrentPlan(studentID: UUID) async throws -> StudentPlanView? {
    await store.getPublishedProjection(forStudent: studentID)
  }

  public func refreshCurrentPlan(studentID: UUID) async throws -> StudentPlanView? {
    let plan = try await fetchCurrentPlan(studentID: studentID)
    guard FinishLaterDemo.selected == .silent, let plan,
      let completed = await SilentDemoCompletion.shared.consume(for: plan, student: studentID)
    else { return plan }
    let updated = updatingDay(plan.days[1].id, in: plan, completedAt: completed, source: "silent")
    await store.savePublishedProjection(updated, forStudent: studentID)
    return updated
  }

  public func fetchDay(studentID: UUID, dayID: UUID) async throws -> StudentPlanDay? {
    try await fetchCurrentPlan(studentID: studentID)?.days.first { $0.id == dayID }
  }

  public func fetchCycleDays(studentID: UUID) async throws -> [StudentPlanDay] {
    guard let plan = try await fetchCurrentPlan(studentID: studentID) else { return [] }
    return StudentPlanSequence.orderedDays(in: plan)
  }

  public func completeWarmup(id: UUID, studentID: UUID) async throws -> PreTrainingWarmup {
    guard let plan = try await fetchCurrentPlan(studentID: studentID),
      var routine = plan.days.first(where: { $0.id == id })?.warmup
    else { throw PlanDayCompletionError.unavailable }
    if routine.doneAt != nil { return routine }
    routine.doneAt = now()
    let updated = plan.updatingDates { day in
      var updated = day
      if day.id == id { updated.warmup = routine }
      return updated
    }
    await store.savePublishedProjection(updated, forStudent: studentID)
    return routine
  }

  public func completeDay(id: UUID, studentID: UUID) async throws -> PlanDayCompletion {
    try await completeDay(id: id, studentID: studentID, actualCompletionDate: nil)
  }

  public func completeDay(id: UUID, studentID: UUID, actualCompletionDate: String?) async throws
    -> PlanDayCompletion
  {
    guard let plan = try await fetchCurrentPlan(studentID: studentID),
      plan.days.contains(where: { $0.id == id })
    else {
      throw PlanDayCompletionError.planNotActive
    }
    if let day = plan.days.first(where: { $0.id == id }), let completedAt = day.completedAt {
      return PlanDayCompletion(
        id: id,
        dayID: id,
        studentID: studentID,
        source: day.completionSource ?? "manual",
        completedAt: completedAt, actualCompletionDate: day.actualCompletionDate
      )
    }

    let completedAt = now()
    let updated = updatingDay(
      id,
      in: plan,
      completedAt: completedAt,
      source: "manual", actualDate: actualCompletionDate
    )
    await store.savePublishedProjection(updated, forStudent: studentID)
    return PlanDayCompletion(
      id: id,
      dayID: id,
      studentID: studentID,
      source: "manual",
      completedAt: completedAt, actualCompletionDate: actualCompletionDate
    )
  }

  public func undoDayCompletion(id: UUID, studentID: UUID) async throws {
    guard let plan = try await fetchCurrentPlan(studentID: studentID) else {
      throw PlanDayCompletionError.planNotActive
    }
    guard let target = plan.days.first(where: { $0.id == id }),
      let completedAt = target.completedAt
    else {
      // Mirrors backend NO_COMPLETION_TO_UNDO idempotent convergence.
      return
    }
    let latest = plan.days.compactMap { day -> (StudentPlanDay, Date)? in
      day.completedAt.map { (day, $0) }
    }
    .max { lhs, rhs in
      if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
      return lhs.0.id.uuidString < rhs.0.id.uuidString
    }
    guard latest?.0.id == id else {
      throw PlanDayCompletionError.notLatestCompletion
    }
    guard now().timeIntervalSince(completedAt) < Self.completionUndoWindow else {
      throw PlanDayCompletionError.undoWindowPassed
    }

    let updated = updatingDay(id, in: plan, completedAt: nil, source: nil)
    await store.savePublishedProjection(updated, forStudent: studentID)
  }

  private func updatingDay(
    _ dayID: UUID,
    in plan: StudentPlanView,
    completedAt: Date?,
    source: String?, actualDate: String? = nil
  ) -> StudentPlanView {
    let days = plan.days.map { day in
      guard day.id == dayID else { return day }
      return day.replacingCompletion(
        completedAt: completedAt, source: source, actualDate: actualDate)
    }
    return StudentPlanView(
      cycleID: plan.cycleID,
      dateWindow: plan.dateWindow,
      handoff: plan.handoff,
      daySkipEnabled: plan.daySkipEnabled,
      actualCompletionDateEnabled: plan.actualCompletionDateEnabled,
      weekIndex: days.first(where: { $0.completedAt == nil })?.weekNumber
        ?? days.last?.weekNumber
        ?? plan.weekIndex,
      startDate: plan.startDate,
      endDate: plan.endDate,
      planKind: plan.planKind,
      publishedAt: plan.publishedAt,
      totalShiftDays: plan.totalShiftDays,
      latestShiftCreatedAt: plan.latestShiftCreatedAt,
      days: days
    )
  }
}

extension InMemoryStudentPlanRepository: WeekDateRepository {
  func saveTrainingDates(_ batch: WeekDateBatch, studentID: UUID) async throws -> WeekDateResponse {
    guard let plan = try await fetchCurrentPlan(studentID: studentID), plan.cycleID == batch.planID,
      let window = plan.dateWindow
    else { throw APIError.httpStatus(409, Data()) }
    let updated = plan.updatingDates { day in
      guard let change = batch.changes.first(where: { $0.dayID == day.id }) else { return day }
      return day.moving(to: change.target, coach: day.coachDate ?? change.from)
    }
    await store.savePublishedProjection(updated, forStudent: studentID)
    return WeekDateResponse(
      days: updated.days.map {
        .init(dayID: $0.id, date: $0.date, coachDate: $0.coachDate)
      }, dateWindow: window)
  }

}

extension InMemoryStudentPlanRepository: DaySkipRepository {
  func requestSkip(dayID: UUID, studentID: UUID, clientID: UUID, reason: String)
    async throws -> DaySkip?
  {
    guard let plan = try await fetchCurrentPlan(studentID: studentID), plan.daySkipEnabled,
      let day = plan.days.first(where: { $0.id == dayID })
    else { throw APIError.invalidResponse }
    if day.skip?.status == .pending { return day.skip }
    let skip = DaySkip(id: clientID, status: .pending, reason: reason, requestedAt: now())
    await store.savePublishedProjection(plan.settingSkip(skip, for: dayID), forStudent: studentID)
    return skip
  }

  func removeSkip(dayID: UUID, studentID: UUID) async throws {
    guard let plan = try await fetchCurrentPlan(studentID: studentID) else { return }
    await store.savePublishedProjection(plan.settingSkip(nil, for: dayID), forStudent: studentID)
  }

  func decideSkip(_ status: DaySkip.Status, dayID: UUID, studentID: UUID) async throws {
    guard demoDaySkip, let plan = try await fetchCurrentPlan(studentID: studentID),
      var skip = plan.days.first(where: { $0.id == dayID })?.skip, skip.status == .pending
    else { return }
    skip.status = status
    skip.decidedAt = now()
    await store.savePublishedProjection(plan.settingSkip(skip, for: dayID), forStudent: studentID)
  }
}

import CoreModels
import Foundation
import RepositoryContracts

/// Spec 050: fill the gap left by the old five-rep ceiling, independently of
/// the destructive competition-lift rebuild and the RPE table update.
actor E1RMDeadliftSixMigration {
  private let logs: any StudentTrainingLogRepository
  private let onboarding: any OnboardingProfileReading
  private let plans: any StudentPlanRepository
  private let e1rm: LocalE1RMRepository
  private let marker: any E1RMMigrationStoring

  init(
    logs: any StudentTrainingLogRepository, onboarding: any OnboardingProfileReading,
    plans: any StudentPlanRepository, e1rm: LocalE1RMRepository,
    marker: any E1RMMigrationStoring = UserDefaultsE1RMMigrationStore(
      version: "e1rm-deadlift-six-v1")
  ) {
    self.logs = logs
    self.onboarding = onboarding
    self.plans = plans
    self.e1rm = e1rm
    self.marker = marker
  }

  func runIfNeeded(studentID: UUID) async throws {
    guard !(await marker.isCompleted(studentID: studentID)) else { return }
    try Task.checkCancellation()
    // Cover the network wait too. An edit or deletion can invalidate the fetched logs.
    let snapshot = try await e1rm.historySnapshot(studentId: studentID)
    let range = Date(timeIntervalSince1970: 0)...Date()
    let records: StudentWorkoutLogs
    if let ledger = logs as? any StudentAddedLogRepository {
      records = try await ledger.fetchAllLogs(studentID: studentID, in: range)
      // An offline cache hit must not retire the migration.
      guard records.isAuthoritative else { return }
    } else {
      records = StudentWorkoutLogs(
        planned: try await logs.fetchLogs(studentID: studentID, in: range), added: [])
    }
    let additions = try await missingPoints(
      studentID: studentID, records: records, existing: snapshot.points)
    try Task.checkCancellation()
    guard
      try await e1rm.appendPoints(
        additions, studentId: studentID, ifUnchangedSince: snapshot.revision)
    else { return }
    try Task.checkCancellation()
    await marker.markCompleted(studentID: studentID)
  }

  private func missingPoints(
    studentID: UUID, records: StudentWorkoutLogs, existing: [E1RMHistoryPoint]
  ) async throws -> [E1RMHistoryPoint] {
    let known = Set(existing.map(\.setLogId))
    let planned = records.planned.filter {
      $0.studentID == studentID && $0.reps == 6 && !known.contains($0.id)
        && !$0.isWarmup && $0.filledBy == nil && $0.completed && !$0.failed && !$0.assumed
    }
    let added = records.added.filter {
      $0.studentID == studentID && $0.reps == 6 && !known.contains($0.id)
        && $0.completed && !$0.failed && !$0.assumed
    }
    guard !planned.isEmpty || !added.isEmpty else { return [] }

    let profile = try await onboarding.fetchProfile(studentId: studentID)
    let catalog = try await (plans as? any ExerciseCatalogReading)?.fetchExerciseCatalog() ?? []
    let slots = try await plans.fetchCycleDays(studentID: studentID).flatMap(\.exercises)
    let slotIDs = Dictionary(
      slots.map { ($0.id, $0.exercise.id) }, uniquingKeysWith: { _, last in last })
    let deadlifts = Set(
      (catalog + slots.map(\.exercise)).filter {
        resolveCompetitionFamily(exercise: $0, onboarding: profile) == .deadlift
      }.map(\.id))

    var candidates: [UUID: E1RMHistoryPoint] = [:]
    func consider(
      id: UUID, exerciseID: UUID?, date: Date, weight: Decimal?,
      rpe: (student: Decimal?, coach: Decimal?)
    ) {
      let sourceRPE = rpe.student.map { NSDecimalNumber(decimal: $0).doubleValue }
      let coachRPE = rpe.coach.map { NSDecimalNumber(decimal: $0).doubleValue }
      let effective = coachRPE ?? sourceRPE
      guard let exerciseID, deadlifts.contains(exerciseID), let weight,
        E1RMEligibility.isEligible(reps: 6, rpe: effective, family: .deadlift)
      else { return }
      let kilos = NSDecimalNumber(decimal: weight).doubleValue
      guard let value = E1RMCalculator.calculate(weightKg: kilos, reps: 6, rpe: effective)
      else { return }
      candidates[id] = E1RMHistoryPoint(
        id: UUID(), studentId: studentID, exerciseId: exerciseID, family: .deadlift,
        setLogId: id, computedAt: date, e1RMKg: value, sourceWeightKg: kilos,
        sourceReps: 6, sourceRPE: sourceRPE, sourceCoachRPE: coachRPE)
    }
    for log in planned {
      consider(
        id: log.id, exerciseID: log.exerciseID ?? slotIDs[log.planExerciseID],
        date: log.loggedAt, weight: log.weightKg, rpe: (log.rpe, log.coachRPE))
    }
    for log in added {
      consider(
        id: log.id, exerciseID: log.exerciseID, date: log.loggedAt, weight: log.weightKg,
        rpe: (log.rpe, log.coachRPE))
    }
    return classified(candidates, existing: existing)
  }

  /// Match the recorder's running best without replaying measured weights or emitting PRs.
  private func classified(
    _ candidates: [UUID: E1RMHistoryPoint], existing: [E1RMHistoryPoint]
  ) -> [E1RMHistoryPoint] {
    guard !candidates.isEmpty else { return [] }
    let trusted = E1RMSeries.trustedEligibleRaw(
      points: existing.filter { $0.family == .deadlift && $0.origin == .logged },
      family: .deadlift)
    var best: Double?
    var additions: [E1RMHistoryPoint] = []
    let timeline = (trusted + candidates.values).sorted {
      if $0.computedAt != $1.computedAt { return $0.computedAt < $1.computedAt }
      return $0.setLogId.uuidString < $1.setLogId.uuidString
    }
    for point in timeline {
      if candidates[point.setLogId] != nil {
        let verdict = E1RMPolicy.anomalyVerdict(newE1RMKg: point.e1RMKg, previousBestKg: best)
        additions.append(point.replacing(confidence: verdict == .normal ? .normal : .low))
        if verdict != .normal { continue }
      }
      best = max(best ?? 0, point.e1RMKg)
    }
    return additions
  }
}

import CoreModels
import Foundation

/// Both endpoints are in display units. This is never an input to a set log.
enum RPEWeightRange {
  struct AddedExercise {
    let family: LiftFamily?
    let order: Int
  }

  static func suggest(
    for target: TodayWorkoutSetRowDraft, today: [TodayWorkoutSetRowDraft],
    history: [E1RMHistoryPoint], unit: UnitPreference, now: Date,
    registeredOneRMKg: Decimal? = nil, coachRPE: [UUID: Decimal] = [:],
    addedExercises: [UUID: AddedExercise] = [:]
  ) -> ClosedRange<Double>? {
    guard let family = target.liftFamily, let effort = targetEffort(target),
      let reps = target.prescribed.reps
    else { return nil }
    let set = target.prescribed
    let latest = lastEstimate(
      today, family: family, coachRPE: coachRPE, addedExercises: addedExercises)
    let base =
      latest ?? recentBest(history, family: family, excluding: today, now: now)
      ?? registeredOneRMKg.map(double)
    guard let base,
      let light = E1RMCalculator.suggestedWeight(
        e1RM: base, reps: set.repsMax ?? reps, rpe: double(effort.0)),
      let heavy = E1RMCalculator.suggestedWeight(
        e1RM: base, reps: reps, rpe: double(effort.1))
    else { return nil }
    let step = unit == .kg ? 2.5 : 5
    let factor = unit == .kg ? 1 : double(UnitDisplay.lbPerKg)
    func rounded(_ kilograms: Double) -> Double {
      (kilograms * factor / step + 1e-6).rounded() * step
    }
    let upper = rounded(heavy * 1.025)
    let lower = min(rounded(light * 0.975), upper - step)
    return lower > 0 ? lower...upper : nil
  }

  static func isCandidate(_ target: TodayWorkoutSetRowDraft) -> Bool {
    targetEffort(target) != nil
  }

  private static func targetEffort(_ target: TodayWorkoutSetRowDraft) -> (Decimal, Decimal)? {
    let set = target.prescribed
    let effort: (Decimal, Decimal)
    switch set.intensity {
    case .rpe(let value): effort = (value, value)
    case .rpeRange(let low, let high): effort = (low, high)
    default: return nil
    }
    guard target.liftFamily != nil, target.isCatalogExercise, !target.isAccessory,
      !target.isWarmup, !target.isExtra, !target.isStudentAdded,
      set.setType != .warmup, set.setType != .amrap, !set.isFailure, set.allowsWeightSuggestion,
      set.refRowKey == nil, set.refSetNumber == nil, set.refActualKg == nil,
      set.topSetDropKg == nil, set.percentageAnchor != .topSet,
      set.loadMode == nil || set.loadMode == .rpe || set.loadMode == .rpeRange,
      effort.0 >= 6, effort.0 <= effort.1, effort.1 <= 10,
      let reps = set.reps, reps >= 1, reps <= (set.repsMax ?? reps), (set.repsMax ?? reps) <= 12
    else { return nil }
    return effort
  }

  private static func double(_ value: Decimal) -> Double {
    NSDecimalNumber(decimal: value).doubleValue
  }

  private static func lastEstimate(
    _ rows: [TodayWorkoutSetRowDraft], family: LiftFamily, coachRPE: [UUID: Decimal],
    addedExercises: [UUID: AddedExercise]
  ) -> Double? {
    var latest: (order: (Int, Int), estimate: Double)?
    for row in rows {
      // Extra sets inherit the planned slot. Added exercises use catalog competition
      // identity, since their draft family can also describe a variation.
      let sourceFamily: LiftFamily?
      if row.isExtra {
        sourceFamily =
          rows.first { !$0.isExtra && $0.planExerciseID == row.planExerciseID }?.liftFamily
      } else if row.isStudentAdded {
        sourceFamily = addedExercises[row.exerciseID]?.family
      } else {
        sourceFamily = row.liftFamily
      }
      guard sourceFamily == family else { continue }
      guard row.completed, !row.failed, !row.isWarmup, row.prescribed.setType != .warmup,
        !row.assumed, row.filledBy == nil, let weight = row.actualWeight,
        let reps = row.actualReps,
        let effort = row.loggedSetID.flatMap({ coachRPE[$0] }) ?? row.actualRPE,
        (7...10).contains(effort),
        E1RMEligibility.isEligible(reps: reps, rpe: double(effort), family: family),
        let estimate = E1RMCalculator.calculate(
          weightKg: double(weight), reps: reps, rpe: double(effort))
      else { continue }
      let slot = row.isStudentAdded ? addedExercises[row.exerciseID]?.order : nil
      let order = (slot ?? row.planExerciseSortOrder, row.prescribed.setIndex)
      if let latest, order < latest.order { continue }
      latest = (order, estimate)
    }
    return latest?.estimate
  }

  private static func recentBest(
    _ points: [E1RMHistoryPoint], family: LiftFamily,
    excluding rows: [TodayWorkoutSetRowDraft], now: Date
  ) -> Double? {
    // A training day may straddle midnight or be logged on a different calendar date.
    let excluded = Set(rows.compactMap(\.loggedSetID))
    let window = now.addingTimeInterval(-E1RMPolicy.rollingWindow)...now
    return points.lazy.filter { point in
      point.family == family && point.confidence == .normal
        && !excluded.contains(point.setLogId) && window.contains(point.computedAt)
        && point.sourceWeightKg > 0 && point.sourceReps > 0
        && (7...10).contains(point.effectiveSourceRPE ?? 0)
        && E1RMEligibility.isEligible(point: point, family: family)
        && point.e1RMKg.isFinite && point.e1RMKg > 0
    }.map(\.e1RMKg).max()
  }
}

extension RPEWeightRange {
  private enum Slot: Hashable {
    case planned(UUID, Int)
    case added(UUID)
    case orphan(UUID)
  }

  private struct Source {
    let id: UUID
    let exerciseID: UUID?
    let date: Date
    let today: Bool
    let completed: Bool
    let weight: Decimal?
    let reps: Int
    let rpe: Decimal?
    let coach: Decimal?
  }

  /// A slot can outlive its local ID, its server ID and even its visible row.
  struct HistorySources {
    private var aliases: [UUID: Slot] = [:]
    private var latest: [Slot: Source] = [:]
    private var warmups = Set<Slot>()
    private var local: [Slot: PendingSetRecord] = [:]

    init(
      day: StudentPlanDay, days: [StudentPlanDay], records: StudentWorkoutLogs,
      queue: [PendingSetRecord]
    ) {
      let today = Set(day.exercises.map(\.id))
      for log in records.planned {
        remember(
          .planned(log.planExerciseID, log.setIndex),
          Source(
            id: log.id, exerciseID: log.exerciseID, date: log.loggedAt,
            today: today.contains(log.planExerciseID),
            completed: log.completed && !log.failed && !log.isWarmup,
            weight: log.weightKg, reps: log.reps, rpe: log.rpe, coach: log.coachRPE))
      }
      for log in records.added {
        remember(
          .added(log.id),
          Source(
            id: log.id, exerciseID: log.exerciseID, date: log.loggedAt,
            today: log.planDayID == day.id, completed: log.completed && !log.failed,
            weight: log.weightKg, reps: log.reps, rpe: log.rpe, coach: log.coachRPE))
      }
      // Unconfirmed receipts bridge stale reads. Unsent operations always win in queue order.
      for record in queue where record.synced && !record.confirmed {
        overlay(record, dayID: day.id)
      }
      for record in queue where record.isPending {
        overlay(record, dayID: day.id)
      }
      // An old prescription alone is not evidence that an offline log was deleted.
      for exercise in days.flatMap(\.exercises) {
        for set in exercise.prescribedSets {
          let slot = Slot.planned(exercise.id, set.setIndex)
          if set.setType == .warmup { warmups.insert(slot) }
          if today.contains(exercise.id) || warmups.contains(slot) || latest[slot] != nil {
            aliases[set.id] = slot
          }
        }
      }
    }

    var todayCoachRPE: [UUID: Decimal] {
      aliases.compactMapValues { slot in
        guard let source = latest[slot], source.today else { return nil }
        return source.coach
      }
    }

    private mutating func remember(_ slot: Slot, _ source: Source) {
      aliases[source.id] = slot
      if let previous = latest[slot], previous.date > source.date { return }
      latest[slot] = source
    }

    private mutating func overlay(_ record: PendingSetRecord, dayID: UUID) {
      guard record.restoredAfterRefusal != true, record.videoRemovalError == nil,
        record.draftOnly != true
      else { return }
      let row = record.draft
      let slot: Slot =
        row.isStudentAdded || record.fallbackSetIndex != nil
        ? .added(row.loggedSetID ?? row.id)
        : .planned(row.planExerciseID, row.prescribed.setIndex)
      aliases[record.id] = slot
      aliases[row.id] = slot
      aliases[row.prescribed.id] = slot
      if let id = row.loggedSetID { aliases[id] = slot }
      let previous = latest[slot]
      let date = row.recordedAt ?? record.recordedAt
      if record.synced, let previous, previous.date > date { return }
      if record.deleting {
        // Keep the aliases: a tombstone must not turn into an unmatched offline point.
        latest[slot] = nil
        local[slot] = nil
        return
      }
      local[slot] = record
      latest[slot] = Source(
        id: row.loggedSetID ?? previous?.id ?? row.id, exerciseID: row.exerciseID,
        date: date, today: record.dayID == dayID,
        completed: row.completed && !row.failed && !row.isWarmup
          && row.prescribed.setType != .warmup,
        weight: row.actualWeight, reps: row.actualReps ?? 0, rpe: row.actualRPE,
        coach: previous?.coach)
    }

    /// Points for the 28-day window. `recentBest` still applies the RPE floor, so lighter
    /// sets stay available here as the baseline that keeps typing errors out.
    func points(
      _ stored: [E1RMHistoryPoint], family: LiftFamily,
      resolve: (UUID, E1RMHistoryPoint?) -> LiftFamily?
    ) -> [E1RMHistoryPoint] {
      var newest: [Slot: E1RMHistoryPoint] = [:]
      for point in stored {
        let slot = aliases[point.setLogId] ?? .orphan(point.setLogId)
        if let previous = newest[slot], previous.computedAt > point.computedAt { continue }
        newest[slot] = point
      }
      var settled: [(slot: Slot, point: E1RMHistoryPoint)] = []
      var unproven: [(slot: Slot, point: E1RMHistoryPoint)] = []
      // A replaced value no longer counts itself, but still vouches for its correction.
      var replaced: [E1RMHistoryPoint] = []
      for (slot, point) in newest {
        if case .orphan = slot {
          if resolve(point.exerciseId, point) == family { settled.append((slot, point)) }
          continue
        }
        guard let source = latest[slot],
          resolve(source.exerciseID ?? point.exerciseId, point) == family,
          let revised = measured(slot, source, family: family, stored: point)
        else { continue }
        if abs(revised.e1RMKg - point.e1RMKg) > 1e-6 {
          unproven.append((slot, revised))
          replaced.append(point)
        } else {
          settled.append((slot, revised))
        }
      }
      for (slot, record) in local where newest[slot] == nil {
        guard let source = latest[slot],
          (resolve(record.draft.exerciseID, nil)
            ?? (record.draft.isStudentAdded ? nil : record.draft.liftFamily)) == family,
          let provisional = measured(slot, source, family: family, stored: nil)
        else { continue }
        unproven.append((slot, provisional))
      }
      settled += trusted(unproven, over: settled.map(\.point) + replaced, family: family)
      return settled.filter { latest[$0.slot]?.today != true }.map(\.point)
    }

    /// Before acknowledgement, apply the recorder's trust policy in memory only.
    private func trusted(
      _ unproven: [(slot: Slot, point: E1RMHistoryPoint)], over baseline: [E1RMHistoryPoint],
      family: LiftFamily
    ) -> [(slot: Slot, point: E1RMHistoryPoint)] {
      var best = baseline.lazy.filter {
        $0.origin == .logged && $0.confidence == .normal
          && E1RMEligibility.isEligible(point: $0, family: family)
      }.map(\.e1RMKg).max()
      return unproven.sorted { $0.point.computedAt < $1.point.computedAt }.filter { item in
        guard
          E1RMPolicy.anomalyVerdict(newE1RMKg: item.point.e1RMKg, previousBestKg: best) == .normal
        else { return false }
        best = max(best ?? 0, item.point.e1RMKg)
        return true
      }
    }

    private func measured(
      _ slot: Slot, _ source: Source, family: LiftFamily, stored: E1RMHistoryPoint?
    ) -> E1RMHistoryPoint? {
      let effort = (source.coach ?? source.rpe).map(double)
      guard source.completed, !warmups.contains(slot),
        let weight = source.weight.map(double),
        E1RMEligibility.isEligible(reps: source.reps, rpe: effort, family: family),
        let value = E1RMCalculator.calculate(weightKg: weight, reps: source.reps, rpe: effort),
        let studentID = stored?.studentId ?? local[slot]?.studentID,
        let exerciseID = source.exerciseID ?? stored?.exerciseId
      else { return nil }
      // The stored verdict covers the stored numbers only.
      let verdict = stored.flatMap { abs($0.e1RMKg - value) > 1e-6 ? nil : $0.confidence }
      return E1RMHistoryPoint(
        id: stored?.id ?? source.id, studentId: studentID, exerciseId: exerciseID,
        family: family, setLogId: source.id, computedAt: stored?.computedAt ?? source.date,
        e1RMKg: value, sourceWeightKg: weight, sourceReps: source.reps,
        sourceRPE: source.rpe.map(double), sourceCoachRPE: source.coach.map(double),
        confidence: verdict ?? .normal, origin: stored?.origin ?? .logged)
    }
  }
}

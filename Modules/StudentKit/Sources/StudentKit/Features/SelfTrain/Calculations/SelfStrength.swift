import CoreModels
import Foundation

struct SelfRecord: Sendable {
  let timestamp: Date
  let weight: Double
  var manual = false
  var recordedDay: String?
  var day: String { recordedDay ?? SelfClock.day(timestamp) }
  var value: Double? { weight > 0 ? weight : nil }

  static func replay(_ events: [Self]) -> [Self] {
    var points: [Self] = []
    for event in events.sorted(by: { $0.timestamp < $1.timestamp }) {
      guard event.manual || event.weight > (points.last?.weight ?? 0) else { continue }
      if points.last?.day == event.day { points.removeLast() }
      points.append(event)
    }
    return points
  }

  static func lift(_ exercise: Exercise) -> LiftFamily? {
    guard exercise.createdByCoachID == nil, exercise.isCompetitionLift else { return nil }
    switch (exercise.mainLiftFamily, exercise.competitionStance) {
    case (.squat, nil): return .squat
    case (.bench, nil): return .bench
    case (.deadlift, .conventional): return .deadlift
    default: return nil
    }
  }
}

struct SelfEstimates: Sendable {
  private(set) var points: [LiftFamily: [String: Double]] = [:]
  // Chronological replay. Keep only candidates for the maximum, newest at
  // the back. At most one candidate per gym day survives.
  private var windows: [LiftFamily: [SelfPoint]] = [:]
  private var lastDay: String?
  private var cutoff = ""

  static func estimate(_ row: SelfSet, family: LiftFamily) -> Double? {
    guard let reps = row.reps, let weight = row.weight, !row.warmup,
      E1RMEligibility.isEligible(
        completed: row.completed != nil, failed: row.failed,
        reps: reps, rpe: row.rpe, family: family)
    else { return nil }
    return E1RMCalculator.calculate(weightKg: weight, reps: reps, rpe: row.rpe)
  }
  mutating func add(_ value: Double, for lift: LiftFamily, on day: String) {
    if lastDay != day {
      lastDay = day
      cutoff = SelfClock.offset(day, by: -E1RMPolicy.rollingWindowDays)
    }
    while let first = windows[lift]?.first, first.day <= cutoff {
      windows[lift]?.removeFirst()
    }
    let prior = windows[lift]?.first?.value
    guard E1RMPolicy.anomalyVerdict(newE1RMKg: value, previousBestKg: prior) == .normal else {
      return
    }
    guard value > (points[lift]?[day] ?? 0) else { return }
    while let last = windows[lift]?.last, last.value <= value { windows[lift]?.removeLast() }
    windows[lift, default: []].append(SelfPoint(day: day, value: value))
    points[lift, default: [:]][day] = value
  }
  func best(_ lift: LiftFamily, on day: String) -> Double? {
    let cutoff = SelfClock.offset(day, by: -E1RMPolicy.rollingWindowDays)
    return points[lift]?.compactMap { $0.key > cutoff && $0.key <= day ? $0.value : nil }.max()
  }
  func total(on day: String) -> Double? {
    let values = LiftFamily.allCases.compactMap { best($0, on: day) }
    return values.count == 3 ? values.reduce(0, +) : nil
  }
}

extension SelfWorkout {
  func recordTime(_ row: SelfSet) -> Date {
    func boundary(_ key: String) -> Date {
      let midnight = SelfClock.date(key)
      return Calendar.current.date(
        bySettingHour: StudentSetLog.gymDayCutoffHour, minute: 0, second: 0, of: midnight)
        ?? midnight
    }
    let end = boundary(SelfClock.offset(day, by: 1)) - 0.001
    return min(end, max(boundary(day), row.completed ?? start))
  }

  func records(for exerciseID: UUID) -> [SelfRecord] {
    guard let move = exercises.first(where: { $0.id == exerciseID }) else { return [] }
    return move.working.compactMap { row in
      guard !row.failed, let weight = row.weight, weight > 0 else { return nil }
      return SelfRecord(timestamp: recordTime(row), weight: weight, recordedDay: day)
    }
  }
}

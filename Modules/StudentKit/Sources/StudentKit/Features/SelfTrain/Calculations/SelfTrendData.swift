import CoreModels
import Foundation

enum SelfTrendKind: Sendable {
  case record, e1rm

  func number(_ value: Double) -> String {
    self == .record
      ? selfNumber(value)
      : value.formatted(
        .number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never)
          .precision(.fractionLength(1)))
  }
}

struct SelfPoint: Sendable {
  let day: String
  let value: Double
  var projected = false
}

struct SelfPlot: Sendable {
  let points: [SelfPoint]
  let positions: [Double]
  let today: String

  init(_ points: [SelfPoint], today: String) {
    self.points = points
    self.today = today
    let start = SelfClock.date(points.first?.day ?? today)
    let span = max(1, SelfClock.distance(start, SelfClock.date(today)))
    positions = points.map {
      Double(SelfClock.distance(start, SelfClock.date($0.day))) / Double(span)
    }
  }

  func nearest(_ fraction: Double) -> SelfPoint? {
    positions.indices.min { abs(positions[$0] - fraction) < abs(positions[$1] - fraction) }
      .map { points[$0] }
  }
}

extension SelfClock {
  static func distance(_ start: Date, _ end: Date) -> Int {
    Calendar.current.dateComponents([.day], from: start, to: end).day ?? 0
  }

  static func label(_ day: String, today: String) -> String {
    let date = date(day)
    if day.prefix(4) == today.prefix(4) { return date.formatted(.dateTime.month().day()) }
    return date.formatted(.dateTime.year().month().day())
  }
}

/// Keep every dated event (including a PR reset) for lookups while dragging.
struct SelfTrendData: Sendable {
  let kind: SelfTrendKind
  let today: String
  private var values: [LiftFamily: [SelfPoint]] = [:]
  private(set) var best: [LiftFamily: [Int: SelfPoint]] = [:]

  init(
    ledger: SelfLedger, kind: SelfTrendKind, today: String = SelfClock.day(.now),
    history: [SelfWorkout]? = nil
  ) {
    self.kind = kind
    self.today = today
    if kind == .record {
      for lift in LiftFamily.allCases {
        values[lift] = ledger.records(lift).map { SelfPoint(day: $0.day, value: $0.weight) }
          .sorted { $0.day < $1.day }
      }
    } else {
      let history = history ?? ledger.history
      let estimates = ledger.estimates(history: history)
      for (lift, days) in estimates.points {
        values[lift] = days.map { SelfPoint(day: $0.key, value: $0.value) }
          .sorted { $0.day < $1.day }
      }
      for workout in history {
        for move in workout.exercises {
          guard let exercise = ledger.catalog[move.id],
            let lift = resolveCompetitionFamily(exercise: exercise, onboarding: nil)
          else { continue }
          for row in move.working where !row.failed {
            guard let reps = row.reps, let weight = row.weight,
              weight > (best[lift]?[reps]?.value ?? 0)
            else { continue }
            best[lift, default: [:]][reps] = SelfPoint(day: workout.day, value: weight)
          }
        }
      }
    }
  }

  func value(_ lift: LiftFamily?, on day: String) -> Double? {
    guard let lift else {
      let numbers = LiftFamily.allCases.compactMap { value($0, on: day) }
      return numbers.count == 3 ? numbers.reduce(0, +) : nil
    }
    guard let entries = values[lift] else { return nil }
    var lower = 0
    var upper = entries.count
    while lower < upper {
      let mid = (lower + upper) / 2
      if entries[mid].day <= day { lower = mid + 1 } else { upper = mid }
    }
    guard lower > 0 else { return nil }
    if kind == .record {
      let weight = entries[lower - 1].value
      return weight > 0 ? weight : nil
    }
    let cutoff = SelfClock.offset(day, by: -E1RMPolicy.rollingWindowDays)
    return entries[..<lower].reversed().prefix { $0.day > cutoff }.map(\.value).max()
  }

  func current(_ lift: LiftFamily?) -> Double? { value(lift, on: today) }

  func series(_ lift: LiftFamily?, after: String = "") -> [SelfPoint] {
    let families = lift.map { [$0] } ?? LiftFamily.allCases
    var days = Set(families.flatMap { values[$0, default: []].map(\.day) })
    let projectsToday = kind == .e1rm && days.insert(today).inserted
    return days.filter { $0 > after && $0 <= today }.sorted().compactMap { day in
      value(lift, on: day).map {
        SelfPoint(day: day, value: $0, projected: projectsToday && day == today)
      }
    }
  }

  func plot(_ lift: LiftFamily?) -> SelfPlot {
    var points = series(lift)
    if kind == .record, current(lift) == nil, let last = points.last {
      let families = lift.map { [$0] } ?? LiftFamily.allCases
      let reset = families.compactMap { family in
        values[family]?.first { $0.day > last.day && $0.day <= today && $0.value == 0 }
      }.min { $0.day < $1.day }
      if let reset { points.append(reset) }
    }
    return SelfPlot(points, today: today)
  }
}

extension SelfTrainStore {
  func stepRecord(_ lift: LiftFamily, by step: Double) async {
    let previous = ledger.records(lift).last?.value
    if let previous {
      await record(lift, weight: previous + step)
    } else if step > 0 {
      await record(lift, weight: 20)
    }
  }
}

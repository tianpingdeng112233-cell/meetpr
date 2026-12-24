import CoreModels
import Foundation

struct PlanNotice: Equatable, Sendable {
  struct Position: Codable, Comparable, Sendable {
    let week: Int
    let weekday: Int
    let order: Int

    init(_ day: StudentPlanDay) {
      week = day.weekNumber
      weekday = day.dayOfWeek
      order = day.sortOrder
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
      (lhs.week, lhs.weekday, lhs.order) < (rhs.week, rhs.weekday, rhs.order)
    }
  }

  struct Plan: Sendable {
    let id: UUID
    let name: String
    let status: StudentPlanHandoff.Status
    let days: [StudentPlanDay]
    var updatedAt: Date?
  }

  struct Receipt: Codable, Equatable, Sendable {
    let last: Position?
    let count: Int
    var throughWeek: Int?
    let updatedAt: Date?
  }
  typealias Record = [UUID: Receipt]

  enum Kind: Sendable { case new, extended, partial }

  let kind: Kind
  let receipt: Receipt
  let planID: UUID
  let name: String
  let days: [StudentPlanDay]
  let isUpcoming: Bool

  static func evaluate(record: Record?, plans: [Plan], hasHistory: Bool)
    -> (notice: PlanNotice?, record: Record)
  {
    var result = record ?? [:]
    var notice: PlanNotice?
    for plan in plans {
      let ordered = StudentPlanSequence(days: plan.days).orderedDays
      let receipt = Receipt(
        last: ordered.last.map(Position.init), count: ordered.count, updatedAt: plan.updatedAt)
      if plan.status == .past || ordered.allSatisfy({ $0.completedAt != nil })
        || (record == nil && (hasHistory || plan.status != .current))
      {
        result[plan.id] = receipt
        continue
      }
      let previous = result[plan.id]
      // Handoff-only baselines lack the original slots. A newly visible day
      // beyond the old plan length is provably new. Never infer a tail from
      // the first N days of the edited plan (middle insertions shift indices).
      let additional = ordered.filter { day in
        if let last = previous?.last { return last < Position(day) }
        if let week = previous?.throughWeek { return day.weekNumber > week }
        return true
      }
      guard !additional.isEmpty else {
        result[plan.id] = receipt
        continue
      }
      let partial = previous?.last?.week == additional.last?.weekNumber
      let kind: Kind = previous == nil ? .new : (partial ? .partial : .extended)
      if notice == nil || (notice?.kind != .new && kind == .new) {
        notice = PlanNotice(
          kind: kind, receipt: receipt, planID: plan.id, name: plan.name, days: additional,
          isUpcoming: plan.status == .upcoming)
      }
    }
    return (notice, result)
  }
}

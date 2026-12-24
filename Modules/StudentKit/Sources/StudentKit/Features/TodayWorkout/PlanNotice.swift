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
    var publishedAt: Date?

    func existed(at time: Date) -> Bool {
      guard let updatedAt else { return false }
      return updatedAt <= time && (publishedAt ?? updatedAt) <= time
    }
  }

  struct Receipt: Codable, Equatable, Sendable {
    let last: Position?
    let count: Int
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

  static func evaluate(
    record: Record?, plans: [Plan], hasHistory: Bool, trainedAt: Date? = nil
  )
    -> (notice: PlanNotice?, record: Record)
  {
    var result = record ?? [:]
    var notice: PlanNotice?
    for plan in plans {
      let ordered = StudentPlanSequence(days: plan.days).orderedDays
      let receipt = Receipt(
        last: ordered.last.map(Position.init), count: ordered.count, updatedAt: plan.updatedAt)
      let silent =
        (record == nil && (hasHistory || plan.status != .current))
        || trainedAt.map { plan.existed(at: $0) } == true
      if silent || plan.status == .past || ordered.allSatisfy({ $0.completedAt != nil }) {
        result[plan.id] = receipt
        continue
      }
      let previous = result[plan.id]
      let additional = ordered.filter { day in
        previous?.last.map { $0 < Position(day) } ?? true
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

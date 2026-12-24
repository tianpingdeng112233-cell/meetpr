import CoreModels
import Foundation

enum PlanNoticeDemo: String, Sendable {
  case first, extended, half, next

  static var selected: Self? {
    let arguments = ProcessInfo.processInfo.arguments
    guard TrainingFlowDemoScenario.usesTrainingPage,
      let index = arguments.firstIndex(of: "--plan-notice-demo"),
      arguments.indices.contains(index + 1)
    else { return nil }
    return Self(rawValue: arguments[index + 1])
  }

  @MainActor
  func prepare(in session: PlanNoticeSession, studentID: UUID) {
    let reference = Date(timeIntervalSince1970: 1_798_588_800)  // 2026-12-30 UTC
    let id = UUID()
    let isNew = self == .first || self == .next
    let count = self == .next ? 8 : self == .half ? 5 : 6
    let days = (1...count).flatMap { week in
      [0, 2, 3, 5].map { offset in
        StudentPlanDay(
          id: UUID(), weekNumber: week, dayOfWeek: offset + 1,
          date: reference.addingTimeInterval(Double((week - (isNew ? 1 : 5)) * 7 + offset) * 86400),
          exercises: [])
      }
    }
    let plan = PlanNotice.Plan(
      id: id, name: self == .next ? "赛前强度期" : "冬季力量期",
      status: self == .next ? .upcoming : .current, days: days)
    var previous = plan
    if !isNew {
      previous = .init(
        id: id, name: plan.name, status: .current,
        days: Array(days.prefix(self == .half ? 18 : 16)))
    }
    session.receive(isNew ? [] : [previous], hasHistory: true)
    session.receive([plan], hasHistory: false)
  }
}

import CoreModels
import Foundation

extension StudentDemoSeed {
  /// W3D2 was missed. W3D3 and W4D1 were finished out of order.
  public static func daySkipPlan() -> StudentPlanView {
    let first = Date(timeIntervalSince1970: 1_797_811_200)  // 2026-12-21 UTC
    let seed = makePlanView(today: first, selectedCalendar: PlanCalendarDayIdentity.utcCalendar)
    let days = seed.days.prefix(6).enumerated().map { index, day in
      let offset = (index / 3) * 7 + (index % 3) * 2
      let date = first.addingTimeInterval(Double(offset * 86_400))
      let done = [0, 2, 3].contains(index)
      return StudentPlanDay(
        id: day.id, weekNumber: 3 + index / 3, dayOfWeek: index % 3 * 2 + 1,
        date: date, completedAt: done ? date : nil, completionSource: done ? "manual" : nil,
        exercises: day.exercises)
    }
    return StudentPlanView(
      cycleID: seed.cycleID, daySkipEnabled: true, weekIndex: 3,
      startDate: first.addingTimeInterval(-14 * 86_400), days: days)
  }
}

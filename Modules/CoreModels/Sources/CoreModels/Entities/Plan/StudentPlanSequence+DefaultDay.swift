import Foundation

extension StudentPlanSequence {
  /// Plans arrive in handoff order. A fallback can be replaced when another published plan loads.
  public static func defaultDay(
    in plans: [StudentPlanView], lastRecordedAt: [UUID: Date], now: Date, calendar: Calendar
  ) -> (day: StudentPlanDay, isFallback: Bool)? {
    let today = StudentSetLog.gymDay(of: now, calendar: calendar)
    var last: StudentPlanDay?
    for plan in plans {
      let days = trainingDays(in: plan)
      if let day = days.first(where: { day in
        guard day.completedAt == nil else { return false }
        guard let latest = lastRecordedAt[day.id] else { return true }
        return StudentSetLog.gymDay(of: latest, calendar: calendar) >= today
      }) {
        return (day, false)
      }
      last = days.last ?? last
    }
    return last.map { ($0, true) }
  }

  public static func trainingDays(in plan: StudentPlanView) -> [StudentPlanDay] {
    orderedDays(in: plan).filter { day in
      day.exercises.contains { !$0.prescribedSets.isEmpty }
    }
  }
}

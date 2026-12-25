import CoreModels
import Foundation

/// Sequence editability is independent of recommended calendar dates.
enum FlexibleTrainingDay {
  private static let completionUndoWindow: TimeInterval = 7 * 24 * 3600

  static func canWrite(
    _ day: StudentPlanDay, in days: [StudentPlanDay],
    row: TodayWorkoutSetRowDraft? = nil, pastPlan: Bool = false, now: Date = Date(),
    calendar: Calendar = .current
  ) -> Bool {
    guard let stored = days.first(where: { $0.id == day.id }) else { return false }
    guard let date = day.completedAt ?? stored.completedAt else { return !pastPlan }
    guard (day.completionSource ?? stored.completionSource) != "backfill" else { return false }
    if row?.isPlanOnlyFill == true { return false }
    if StudentSetLog.gymDay(of: date, calendar: calendar)
      == StudentSetLog.gymDay(of: now, calendar: calendar)
    {
      return true
    }
    guard let row, TrainingSetProgress.isPrescribed(row), row.filledBy == nil else { return false }
    return row.needsTrainingResult
      || row.loggedDate == TodayWorkoutViewModel.gymDate(now, calendar: calendar)
  }

  static func canUndo(_ dayID: UUID, days: [StudentPlanDay], now: Date) -> Bool {
    let latest = days.filter { $0.completedAt != nil }.max {
      ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast)
    }
    guard latest?.id == dayID, let date = latest?.completedAt else { return false }
    return now.timeIntervalSince(date) < completionUndoWindow
  }
}

extension PrescribedSet {
  /// The plan's fill marker, unless the log already has a result or was cleared
  /// after the day was completed.
  func planFill(replacing log: StudentSetLog?, completedAt: Date?) -> String? {
    guard let completedAt else { return nil }
    if let log, !log.needsTrainingResult || log.loggedAt > completedAt { return nil }
    return filledBy
  }
}

extension TodayWorkoutSetRowDraft {
  // A plan marker alone cannot identify the server record for an edit.
  var isPlanOnlyFill: Bool { prescribed.filledBy != nil && filledBy != nil && !hasSavedRecord }
}

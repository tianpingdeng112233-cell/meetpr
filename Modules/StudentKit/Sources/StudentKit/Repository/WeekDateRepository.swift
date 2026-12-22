import CoreModels
import Foundation
import Networking
import RepositoryContracts

protocol WeekDateRepository: StudentPlanRepository {
  func saveWeek(_ batch: WeekDateBatch, studentID: UUID) async throws -> WeekDateResponse
  func hasSeenWeekDateIntro(studentID: UUID) async throws -> Bool
  func markWeekDateIntroSeen(studentID: UUID) async throws
}

extension WeekDateResponse {
  func applying(to plan: StudentPlanView) -> StudentPlanView {
    var result = plan.updatingDates { day in
      guard let saved = days.first(where: { $0.dayID == day.id }) else { return day }
      return day.moving(to: saved.date, coach: saved.coachDate ?? saved.date)
    }
    result.weekDateOptions = weekDateOptions
    return result
  }
}

/// A plan may still be waiting for network or workout history when a write succeeds.
/// Only patch reads already in flight so later coach updates remain authoritative.
struct WeekDateWrites {
  private(set) var revision = 0
  private var writes: [UUID: [Int: (revision: Int, result: WeekDateResponse)]] = [:]

  mutating func record(_ result: WeekDateResponse, for planID: UUID) {
    revision += 1
    writes[planID, default: [:]][result.weekNumber] = (revision, result)
  }

  func applying(to plan: StudentPlanView, since start: Int) -> StudentPlanView {
    guard start < revision, let changes = writes[plan.cycleID] else { return plan }
    return changes.values.filter { $0.revision > start }
      .sorted { $0.revision < $1.revision }
      .reduce(plan) { $1.result.applying(to: $0) }
  }
}

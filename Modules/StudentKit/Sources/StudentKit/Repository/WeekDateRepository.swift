import CoreModels
import Foundation
import Networking
import RepositoryContracts

protocol WeekDateRepository: StudentPlanRepository {
  func saveTrainingDates(_ batch: WeekDateBatch, studentID: UUID) async throws -> WeekDateResponse
  func seenTrainingIntros(studentID: UUID) async throws -> Set<TrainingIntro>
  func markTrainingIntroSeen(_ intro: TrainingIntro, studentID: UUID) async throws
}

extension WeekDateResponse {
  func applying(to plan: StudentPlanView) -> StudentPlanView {
    var result = plan.updatingDates { day in
      guard let saved = days.first(where: { $0.dayID == day.id }) else { return day }
      return day.moving(to: saved.date, coach: saved.coachDate ?? saved.date)
    }
    result.dateWindow = dateWindow
    return result
  }
}

/// A plan may still be waiting for network or workout history when a write succeeds.
/// Only patch reads already in flight so later coach updates remain authoritative.
struct WeekDateWrites {
  private(set) var revision = 0
  private var writes: [UUID: (revision: Int, result: WeekDateResponse)] = [:]

  mutating func record(_ result: WeekDateResponse, for planID: UUID) {
    revision += 1
    writes[planID] = (revision, result)
  }

  func applying(to plan: StudentPlanView, since start: Int) -> StudentPlanView {
    guard let write = writes[plan.cycleID], write.revision > start else { return plan }
    return write.result.applying(to: plan)
  }
}

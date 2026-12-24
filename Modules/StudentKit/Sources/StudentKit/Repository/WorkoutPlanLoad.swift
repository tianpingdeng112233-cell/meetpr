import CoreModels
import Foundation
import Networking
import RepositoryContracts

/// Transport provenance stays out of the Codable workout cache. A restored plan
/// is still usable for training, but never establishes or advances a receipt.
struct WorkoutPlanLoad: Sendable {
  let plan: StudentPlanView?
  var isFresh = true
  var publications: [UUID: PlanDTO] = [:]

  static func read(
    from repository: any StudentPlanRepository, studentID: UUID, allowCache: Bool = false
  ) async throws -> Self {
    if let backend = repository as? BackendStudentPlanRepository {
      return try await backend.workoutPlan(studentID: studentID, allowCache: allowCache)
    }
    let plan =
      allowCache
      ? try await repository.fetchCurrentPlan(studentID: studentID)
      : try await repository.refreshCurrentPlan(studentID: studentID)
    return Self(plan: plan)
  }

  func entries(for request: BindRequest) -> [StudentPlanHandoff.Entry] {
    guard isFresh, let plan, let handoff = plan.handoff, plan.cycleID == handoff.currentPlanID
    else { return [] }
    return handoff.plans.filter { entry in
      guard let publication = publications[entry.id] else { return publications.isEmpty }
      guard let start = request.respondedAt, let published = publication.publishedAt else {
        return false
      }
      return publication.traineeID == request.studentId && publication.coachID == request.coachId
        && published >= start && publication.status == .published
    }
  }
}

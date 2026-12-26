import CoreModels
import Foundation

extension APIClient {
  public func createPlan(
    _ request: CreatePlanRequestDTO,
    accessToken: String
  ) async throws -> PlanDTO {
    try await post(path: "/plans", body: request, accessToken: accessToken)
  }

  public func createPlanDay(
    planID: UUID,
    _ request: CreatePlanDayRequestDTO,
    accessToken: String
  ) async throws -> PlanDayDTO {
    try await post(
      path: "/plans/\(planID.uuidString)/days",
      body: request,
      accessToken: accessToken
    )
  }

  public func createPlanExercise(
    dayID: UUID,
    _ request: CreatePlanExerciseRequestDTO,
    accessToken: String
  ) async throws -> PlanExerciseDTO {
    try await post(
      path: "/plans/days/\(dayID.uuidString)/exercises",
      body: request,
      accessToken: accessToken
    )
  }

  public func createPlanSet(
    planExerciseID: UUID,
    _ request: CreatePlanSetRequestDTO,
    accessToken: String
  ) async throws -> PlanSetDTO {
    try await post(
      path: "/plans/exercises/\(planExerciseID.uuidString)/sets",
      body: request,
      accessToken: accessToken
    )
  }

  public func publishPlan(id: UUID, accessToken: String) async throws -> PlanDTO {
    try await post(path: "/plans/\(id.uuidString)/publish", accessToken: accessToken)
  }

  public func studentPlans(
    studentID: UUID,
    status: [PlanStatus] = [],
    includeAll: Bool = false,
    accessToken: String
  ) async throws -> PlansResponseDTO {
    var queryItems =
      status.isEmpty
      ? []
      : [URLQueryItem(name: "status", value: status.map(\.rawValue).joined(separator: ","))]

    if includeAll { queryItems.append(URLQueryItem(name: "include_all", value: "true")) }

    return try await get(
      path: "/students/\(studentID.uuidString)/plans",
      queryItems: queryItems,
      accessToken: accessToken, headers: ["X-MeetPR-Targets": "3"]
    )
  }

  public func planHandoff(studentID: UUID, accessToken: String) async throws -> PlanHandoffDTO {
    try await get(path: "/students/\(studentID.uuidString)/plan-handoff", accessToken: accessToken)
  }

  public func plan(id: UUID, accessToken: String) async throws -> PlanWithChildrenDTO {
    try await get(
      path: "/plans/\(id.uuidString)", accessToken: accessToken, headers: ["X-MeetPR-Targets": "3"])
  }

  public func completePlanDay(
    id: UUID, accessToken: String, actualCompletionDate: String? = nil,
    fill: [DayCompletionFill]? = nil
  )
    async throws
    -> PlanDayCompletionDTO
  {
    if actualCompletionDate != nil || fill != nil {
      return try await post(
        path: "/plans/days/\(id.uuidString)/complete",
        body: CompletionBody(
          actualCompletionDate: actualCompletionDate, fill: fill,
          fillRemaining: fill.map { _ in true }), accessToken: accessToken)
    }
    return try await post(path: "/plans/days/\(id.uuidString)/complete", accessToken: accessToken)
  }

  public func undoPlanDayCompletion(id: UUID, accessToken: String) async throws {
    try await deleteNoContent(
      path: "/plans/days/\(id.uuidString)/complete",
      accessToken: accessToken
    )
  }
}

private struct CompletionBody: Encodable {
  let actualCompletionDate: String?
  let fill: [DayCompletionFill]?
  let fillRemaining: Bool?
}

private struct WarmupCompletionDTO: Decodable {
  let warmup: WarmupReferenceDTO
  let warmupContents: [String: WarmupTemplateDTO]
}

extension APIClient {
  public func completeWarmup(id: UUID, accessToken: String) async throws -> PreTrainingWarmup {
    let response: WarmupCompletionDTO = try await post(
      path: "/plans/days/\(id.uuidString)/warmup/complete", accessToken: accessToken)
    guard let result = response.warmup.resolve(response.warmupContents), result.doneAt != nil
    else { throw APIError.invalidResponse }
    return result
  }
}

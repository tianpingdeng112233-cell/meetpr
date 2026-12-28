import CoreModels
import Foundation

extension APIClient {
  public func selfProfile(token: String) async throws -> SelfProfileDTO {
    try await get(path: "/self-train/state", accessToken: token)
  }

  public func setTrainingMode(_ mode: SelfModeDTO, token: String) async throws -> SelfProfileDTO {
    try await put(
      path: "/self-train/mode", body: ["training_mode": mode.rawValue], accessToken: token)
  }

  public func selfPage(after: Int, token: String) async throws -> SelfPageDTO {
    try await get(
      path: "/self-train/workouts",
      queryItems: [
        URLQueryItem(name: "after", value: String(after)),
        URLQueryItem(name: "limit", value: "200"),
      ], accessToken: token)
  }

  public func selfHistory(student: UUID, through day: String, token: String) async throws
    -> SelfHistoryDTO
  {
    try await get(
      path: "/students/\(student.uuidString)/sets",
      queryItems: [
        URLQueryItem(name: "from", value: "1900-01-01"), URLQueryItem(name: "to", value: day),
        URLQueryItem(name: "scope", value: "all"),
      ], accessToken: token)
  }

  public func saveSelfWorkout(id: UUID, revision: Int, body: SelfWorkoutDTO?, token: String)
    async throws -> SelfChangeDTO?
  {
    let path = "/self-train/workouts/" + id.uuidString
    do {
      if let body {
        try await putNoContent(path: path, body: body, accessToken: token)
      } else {
        try await deleteNoContent(
          path: path, queryItems: [URLQueryItem(name: "revision", value: String(revision))],
          accessToken: token)
      }
      return nil
    } catch APIError.httpStatus(409, let data) {
      return try MeetPRCodec.decoder.decode(SelfConflictDTO.self, from: data).current
    }
  }

  public func saveSelfDay(id: UUID, day: SelfDayDTO?, token: String) async throws {
    struct Body: Encodable {
      let name: String
      let position: Int
      let exerciseIds: [UUID]
    }
    let path = "/self-train/days/" + id.uuidString
    if let day {
      try await putNoContent(
        path: path,
        body: Body(name: day.name, position: day.position, exerciseIds: day.exerciseIds),
        accessToken: token)
    } else {
      try await deleteNoContent(path: path, accessToken: token)
    }
  }

  public func saveSelfPR(_ entry: SelfPRDTO, token: String) async throws {
    struct Body: Encodable {
      let lift: LiftFamily
      let entryDate: String
      let weightKg: Double
      let recordedAt: String
    }
    let body = Body(
      lift: entry.lift, entryDate: entry.entryDate, weightKg: entry.weightKg,
      recordedAt: entry.recordedAt.ISO8601Format(.init(includingFractionalSeconds: true)))
    try await putNoContent(
      path: "/self-train/pr-entries/" + entry.id.uuidString, body: body, accessToken: token)
  }
}

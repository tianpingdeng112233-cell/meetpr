import CoreModels
import Foundation

public struct WeekDateWrite: Encodable, Sendable {
  let dayID: UUID
  let fromDate: String
  let toDate: String

  public init(dayID: UUID, from: Date, to target: Date) {
    self.dayID = dayID
    fromDate = WireFormatting.dateOnlyString(from: from)
    toDate = WireFormatting.dateOnlyString(from: target)
  }
}

public struct WeekDateResult: Decodable, Sendable {
  public let dayID: UUID
  public let date: Date
  public let coachDate: Date?

  private enum CodingKeys: String, CodingKey {
    case dayID = "dayId"
    case date, coachDate
  }

  public init(dayID: UUID, date: Date, coachDate: Date?) {
    self.dayID = dayID
    self.date = date
    self.coachDate = coachDate
  }
}

public struct WeekDateResponse: Decodable, Sendable {
  public let weekNumber: Int
  public let days: [WeekDateResult]
  public let weekDateOptions: [WeekDateOptions]

  public init(weekNumber: Int, days: [WeekDateResult], weekDateOptions: [WeekDateOptions]) {
    self.weekNumber = weekNumber
    self.days = days
    self.weekDateOptions = weekDateOptions
  }
}

extension APIClient {
  public func updateWeekDates(
    planID: UUID, week: Int, days: [WeekDateWrite], accessToken: String
  ) async throws -> WeekDateResponse {
    try await put(
      path: "/plans/\(planID)/weeks/\(week)/dates", body: ["days": days], accessToken: accessToken)
  }
}

extension APIClient {
  public func hasSeenWeekDateIntro(accessToken: String) async throws -> Bool {
    struct Intros: Decodable { let seen: [String] }
    let result: Intros = try await get(path: "/me/intros", accessToken: accessToken)
    return result.seen.contains("student_week_dates")
  }

  public func markWeekDateIntroSeen(accessToken: String) async throws {
    try await putNoContent(
      path: "/me/intros/student_week_dates", body: [String: String](), accessToken: accessToken)
  }
}

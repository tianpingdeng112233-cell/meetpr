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
  public let days: [WeekDateResult]
  public let dateWindow: TrainingDateWindow?

  public init(days: [WeekDateResult], dateWindow: TrainingDateWindow?) {
    self.days = days
    self.dateWindow = dateWindow
  }
}

extension APIClient {
  public func updateTrainingDates(
    planID: UUID, days: [WeekDateWrite], accessToken: String
  ) async throws -> WeekDateResponse {
    try await put(
      path: "/plans/\(planID)/training-dates", body: ["days": days], accessToken: accessToken)
  }
}

public enum TrainingIntro: String, CaseIterable, Sendable {
  case dates = "student_date_calendar"
  case history = "student_history_picker"
}

extension APIClient {
  public func seenTrainingIntros(accessToken: String) async throws -> Set<TrainingIntro> {
    struct Intros: Decodable { let seen: [String] }
    let result: Intros = try await get(path: "/me/intros", accessToken: accessToken)
    return Set(result.seen.compactMap(TrainingIntro.init(rawValue:)))
  }

  public func markTrainingIntroSeen(_ intro: TrainingIntro, accessToken: String) async throws {
    try await putNoContent(
      path: "/me/intros/\(intro.rawValue)", body: [String: String](), accessToken: accessToken)
  }

  public func hasSeenWeekDateIntro(accessToken: String) async throws -> Bool {
    try await seenTrainingIntros(accessToken: accessToken).contains(.dates)
  }

  public func markWeekDateIntroSeen(accessToken: String) async throws {
    try await markTrainingIntroSeen(.dates, accessToken: accessToken)
  }
}

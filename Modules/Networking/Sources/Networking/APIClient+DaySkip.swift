import CoreModels
import Foundation

/// Keep unknown statuses out of the projection without losing the surrounding plan.
struct DaySkipPayload: Codable, Equatable, Sendable {
  let value: DaySkip?

  private enum CodingKeys: String, CodingKey { case status }

  init(from decoder: Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    let status = try fields.decode(String.self, forKey: .status)
    value = DaySkip.Status(rawValue: status) == nil ? nil : try DaySkip(from: decoder)
  }

  func encode(to encoder: Encoder) throws {
    try value.encode(to: encoder)
  }
}

extension APIClient {
  private struct SkipBody: Encodable {
    let clientId: UUID
    let reason: String
  }

  private struct SkipResponse: Decodable {
    let skip: DaySkipPayload
  }

  public func requestDaySkip(dayID: UUID, clientID: UUID, reason: String, accessToken: String)
    async throws -> DaySkip?
  {
    let response: SkipResponse = try await post(
      path: "/plans/days/\(dayID)/skip-request",
      body: SkipBody(clientId: clientID, reason: reason), accessToken: accessToken)
    return response.skip.value
  }

  public func removeDaySkip(dayID: UUID, accessToken: String) async throws {
    try await deleteNoContent(
      path: "/plans/days/\(dayID)/skip-request", accessToken: accessToken)
  }
}

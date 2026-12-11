import Foundation
import RepositoryContracts

extension NetworkChatRepository {
  public func submitReport(
    in conversationID: UUID, reason: ReportReason, explanation: String?, items: [ReportItem]
  ) async throws {
    struct Request: Encodable {
      let reason: ReportReason
      let explanation: String?
      let items: [ReportItem]
    }
    try await apiClient.postNoContent(
      path: "/conversations/\(conversationID.uuidString)/reports",
      body: Request(reason: reason, explanation: explanation, items: items),
      accessToken: try await session.accessToken())
  }
}

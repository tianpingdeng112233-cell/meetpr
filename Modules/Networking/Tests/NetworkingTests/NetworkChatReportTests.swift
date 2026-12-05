import CoreModels
import Foundation
import RepositoryContracts
import Testing

@testable import Networking

@Test func reportPostsOnlySelectedItemsAndReason() async throws {
  let recorder = ChatRequestRecorder()
  let client = APIClient { request in
    await recorder.record(request)
    return APIResponse(data: Data(), statusCode: 201)
  }
  let repository = NetworkChatRepository(
    apiClient: client, session: ChatSessionStub(), uploader: OSSPartUploader())
  let conversation = UUID()
  let feedback = UUID()
  try await repository.submitReport(
    in: conversation, reason: .adFraud, explanation: nil,
    items: [ReportItem(kind: .feedback, id: feedback)])
  let request = try #require(await recorder.requests().first)
  #expect(request.httpMethod == "POST")
  #expect(request.url?.path == "/conversations/\(conversation.uuidString)/reports")
  let body = try #require(request.httpBody)
  let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
  #expect(Set(object.keys) == ["reason", "items"])
  #expect(object["reason"] as? String == "ad_fraud")
  #expect(
    object["items"] as? [[String: String]] == [["kind": "feedback", "id": feedback.uuidString]])
}

@Test(arguments: [true, false, nil] as [Bool?])
func fetchMessagesPreservesRemovalAcrossWireVersions(removed: Bool?) async throws {
  let fixture = ChatWireFixture.messagesResponse
  let payload =
    removed.map {
      fixture.replacing(#""seq": 40,"#, with: #""seq": 40, "removed": \#($0),"#)
    } ?? fixture
  let client = APIClient { _ in APIResponse(data: Data(payload.utf8), statusCode: 200) }
  let repository = NetworkChatRepository(
    apiClient: client, session: ChatSessionStub(), uploader: OSSPartUploader())
  let page = try await repository.fetchMessages(
    in: ChatWireFixture.conversationID, query: .latest(limit: 50))
  let message = try #require(page.messages.first { $0.seq == 40 })
  #expect(message.isRemoved == (removed == true))
}

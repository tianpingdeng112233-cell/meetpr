import Foundation
import Networking
import Testing

@testable import StudentKit

@MainActor
@Test func feedbackRejectsWhitespaceAndPostsTrimmedMultipart() async {
  let model = FeedbackViewModel()
  model.message = "  \n"
  #expect(!model.canSubmit)
  model.message = "  上传不了 🏋️  "
  model.screenshots = [Data([1, 2, 3])]
  let api = APIClient { request in
    #expect(request.httpMethod == "POST")
    #expect(request.url?.path == "/student/feedback")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
    let body = try #require(String(data: request.httpBody ?? Data(), encoding: .utf8))
    for expected in [
      "category\"\r\n\r\nusage", "message\"\r\n\r\n上传不了 🏋️", "appVersion\"\r\n\r\n1.0",
      "build\"\r\n\r\n46", "platform\"\r\n\r\nios", "name=\"screenshots\"",
      "Content-Type: image/jpeg",
    ] {
      #expect(body.contains(expected))
    }
    #expect(body.components(separatedBy: "Content-Disposition:").count == 7)
    return APIResponse(data: Data(#"{"ok":true}"#.utf8), statusCode: 201)
  }
  await model.submit { draft in
    #expect(!model.canSubmit)
    try await draft.send(api: api, accessToken: "token", version: "1.0", build: "46")
  }
  #expect(model.state == .sent)
}

@MainActor
@Test func feedbackFailureRetainsDraftAndAllowsRetry() async {
  let model = FeedbackViewModel()
  model.category = .complaint
  model.message = String(repeating: "字", count: 501)
  model.screenshots = [Data([42])]
  await model.submit { _ in throw URLError(.notConnectedToInternet) }
  #expect(model.state == .failed)
  #expect(model.message.count == 500)
  #expect(model.category == .complaint)
  #expect(model.screenshots == [Data([42])])
  #expect(model.canSubmit)
}

@MainActor
@Test(arguments: [413, 422, 429, 500])
func rejectedFeedbackCanRetryTheSameMessageAndScreenshots(status: Int) async {
  let model = FeedbackViewModel()
  model.message = "有两张截图"
  model.screenshots = [Data([1]), Data([2])]
  let api = APIClient { _ in APIResponse(data: Data(), statusCode: status) }
  await model.submit { draft in
    try await draft.send(api: api, accessToken: "token", version: "1.0", build: "46")
  }
  #expect(model.state == .failed)
  await model.submit { draft in
    #expect(draft.message == "有两张截图")
    #expect(draft.screenshots == [Data([1]), Data([2])])
    await model.submit { _ in Issue.record("A second tap sent a duplicate request") }
  }
  #expect(model.state == .sent)
}

import Foundation
import Networking
import SwiftUI

enum FeedbackCategory: String, CaseIterable {
  case catalog, usage, suggestion, complaint
}

@MainActor @Observable
final class FeedbackViewModel {
  enum State { case editing, submitting, sent, failed }

  var category: FeedbackCategory? = .usage
  var message = "" {
    didSet { if message.count > 500 { message = String(message.prefix(500)) } }
  }
  var screenshots: [Data] = []
  private(set) var state = State.editing
  var canSubmit: Bool {
    category != nil && state != .submitting && state != .sent && !trimmedMessage.isEmpty
  }
  private var trimmedMessage: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }

  func submit(using send: (AppFeedbackDraft) async throws -> Void) async {
    guard canSubmit, let category else { return }
    state = .submitting
    do {
      try await send(
        AppFeedbackDraft(
          category: category.rawValue, message: trimmedMessage, screenshots: screenshots))
      state = .sent
    } catch {
      state = .failed
    }
  }
}

public struct AppFeedbackDraft: Sendable {
  let category: String
  let message: String
  let screenshots: [Data]

  public func send(api: APIClient, accessToken: String, version: String, build: String) async throws
  {
    let boundary = "MeetPR-\(UUID().uuidString)"
    var body = Data()
    for (key, value) in [
      ("category", category), ("message", message), ("appVersion", version), ("build", build),
      ("platform", "ios"),
    ] {
      body.append(
        contentsOf:
          "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n"
          .utf8)
    }
    for (index, image) in screenshots.enumerated() {
      let filename = "screenshot-\(index + 1).jpg"
      let header = "Content-Disposition: form-data; name=\"screenshots\"; filename=\"\(filename)\""
      body.append(contentsOf: "--\(boundary)\r\n\(header)\r\nContent-Type: image/jpeg\r\n\r\n".utf8)
      body.append(image)
      body.append(contentsOf: "\r\n".utf8)
    }
    body.append(contentsOf: "--\(boundary)--\r\n".utf8)
    let response = try await api.postMultipart(
      path: "/student/feedback", body: body, boundary: boundary, accessToken: accessToken)
    guard response.statusCode == 201,
      try JSONDecoder().decode(FeedbackReceipt.self, from: response.data).accepted
    else {
      throw APIClientError.invalidResponse
    }
  }
}

private struct FeedbackReceipt: Decodable {
  let accepted: Bool
  enum CodingKeys: String, CodingKey { case accepted = "ok" }
}

private enum FeedbackSenderKey: EnvironmentKey {
  static let defaultValue: @Sendable (AppFeedbackDraft) async throws -> Void = { _ in
    throw URLError(.userAuthenticationRequired)
  }
}

extension EnvironmentValues {
  public var submitStudentAppFeedback: @Sendable (AppFeedbackDraft) async throws -> Void {
    get { self[FeedbackSenderKey.self] }
    set { self[FeedbackSenderKey.self] = newValue }
  }
}

extension View {
  public func studentAppFeedback(session: any SessionStateReader) -> some View {
    environment(
      \.submitStudentAppFeedback,
      { draft in
        try await draft.send(
          api: .shared, accessToken: session.accessToken(),
          version: ComplianceStrings.version,
          build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
      })
  }
}

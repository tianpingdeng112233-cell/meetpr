import CoreModels
import Foundation

public actor FeedbackCache {
  private let store: JSONFileCache<[CoachFeedback]>

  public init(directory: URL? = nil) {
    store = JSONFileCache(directory: directory)
  }

  public func save(feedback: [CoachFeedback], studentID: UUID) async throws {
    let fileName = "student-\(studentID.uuidString)-feedback.json"
    // Platform removal is one-way. A response that was in flight before the removal
    // must not write the original text back for offline reads.
    let removed = Dictionary(
      ((await store.load(fileName: fileName)) ?? []).filter(\.isRemoved).map { ($0.id, $0) },
      uniquingKeysWith: { first, _ in first })
    let merged = feedback.map { item in item.isRemoved ? item : removed[item.id] ?? item }
    try await store.save(merged, fileName: fileName)
  }

  public func loadFeedback(studentID: UUID) async -> [CoachFeedback]? {
    await store.load(fileName: "student-\(studentID.uuidString)-feedback.json")
  }
}

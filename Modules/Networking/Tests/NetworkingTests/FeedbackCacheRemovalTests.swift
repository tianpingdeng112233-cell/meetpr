import CoreModels
import Foundation
import Testing

@testable import Networking

@Test func staleFeedbackResponseCannotRestoreRemovedTextInCache() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let studentID = UUID()
  let coachID = UUID()
  let postedAt = Date(timeIntervalSince1970: 1_700_000_000)
  let original = CoachFeedback(
    id: UUID(), coachID: coachID, studentID: studentID, text: "Original", postedAt: postedAt)
  let removed = CoachFeedback(
    id: original.id, coachID: coachID, studentID: studentID, removed: true,
    text: "该内容已被移除", postedAt: postedAt)
  let other = CoachFeedback(
    id: UUID(), coachID: coachID, studentID: studentID, text: "Kept", postedAt: postedAt)

  let cache = FeedbackCache(directory: directory)
  try await cache.save(feedback: [removed, other], studentID: studentID)
  // A request sent before the removal returns afterwards with the original text.
  try await cache.save(feedback: [original, other], studentID: studentID)

  // A fresh cache instance reads the same file, as after an offline relaunch.
  let reloaded = await FeedbackCache(directory: directory).loadFeedback(studentID: studentID)
  #expect(reloaded == [removed, other])
}

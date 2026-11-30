import Foundation
import Observation

/// Offers a successful user-added row to the view; only a visible row consumes the lesson.
@MainActor @Observable final class AllDaySwipeHint {
  private let defaults: UserDefaults
  private var studentID: UUID?
  private(set) var rowID: UUID?

  init(defaults: UserDefaults) { self.defaults = defaults }

  func offer(rowID: UUID, studentID: UUID) {
    guard self.rowID == nil, !defaults.bool(forKey: key(studentID)) else { return }
    self.studentID = studentID
    self.rowID = rowID
  }

  func claim(for rowID: UUID) -> Bool {
    guard self.rowID == rowID, let studentID, !defaults.bool(forKey: key(studentID)) else {
      return false
    }
    defaults.set(true, forKey: key(studentID))
    return true
  }

  func dismiss(for rowID: UUID) {
    if self.rowID == rowID { cancel() }
  }

  func cancel() {
    rowID = nil
    studentID = nil
  }

  private func key(_ studentID: UUID) -> String { "meetpr.addedSetSwipeHint.\(studentID)" }
}

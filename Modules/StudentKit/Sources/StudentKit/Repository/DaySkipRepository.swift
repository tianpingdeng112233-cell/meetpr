import CoreModels
import Foundation

protocol DaySkipRepository: Sendable {
  func requestSkip(dayID: UUID, studentID: UUID, clientID: UUID, reason: String)
    async throws -> DaySkip?
  func removeSkip(dayID: UUID, studentID: UUID) async throws
}

extension StudentPlanView {
  func settingSkip(_ skip: DaySkip?, for id: UUID) -> Self {
    updatingDates { day in
      var day = day
      if day.id == id && day.completedAt == nil { day.skip = skip }
      return day
    }
  }
}

/// A day UUID identifies one plan day. Only overlay writes newer than the read.
struct DaySkipWrites {
  private struct Write {
    let revision: Int
    let skip: DaySkip?
  }
  private(set) var revision = 0
  private var writes: [UUID: [UUID: Write]] = [:]

  mutating func record(_ skip: DaySkip?, dayID: UUID, student: UUID) {
    revision += 1
    writes[student, default: [:]][dayID] = Write(revision: revision, skip: skip)
  }

  func applying(to plan: StudentPlanView, student: UUID, since start: Int) -> StudentPlanView {
    guard start < revision, let updates = writes[student] else { return plan }
    return plan.updatingDates { day in
      guard let write = updates[day.id], write.revision > start, day.completedAt == nil
      else { return day }
      var day = day
      day.skip = write.skip
      return day
    }
  }
}

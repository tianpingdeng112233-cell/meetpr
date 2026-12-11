import Foundation
import Testing

@testable import StudentKit

@Test func meetGrowthRowAndReminderRespectLocalDateUpgradeAndDismissal() {
  let date = "2026-12-05"
  let target = MeetTarget(competitionDate: date, targetWeightClass: "IPF · 76 kg", recorded: false)
  let pending = MeetEntryPresentation(resultCount: 2, target: target, today: "2026-12-06")
  #expect(pending.row == .pending)
  #expect(pending.reminds(firstRun: date, dismissed: []))
  #expect(!pending.reminds(firstRun: "2026-12-06", dismissed: []))
  #expect(!pending.reminds(firstRun: date, dismissed: [date]))
  #expect(MeetEntryPresentation(resultCount: 2, target: target, today: date).row == .results)
  #expect(MeetEntryPresentation(resultCount: 0, target: nil, today: date).row == .empty)
  let recorded = MeetTarget(competitionDate: date, targetWeightClass: nil, recorded: true)
  #expect(
    MeetEntryPresentation(resultCount: 1, target: recorded, today: "2026-12-06").row == .results)
}

@MainActor @Test func meetDismissalSurvivesRelaunchForOnlyThatStudentAndDay() async throws {
  let student = UUID()
  let suite = "meet-results-tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let target = MeetTarget(competitionDate: "2020-01-02", targetWeightClass: nil, recorded: false)
  func session(for student: UUID) -> MeetResultStore {
    MeetResultStore(
      studentID: student, onboarding: InMemoryOnboardingRepository(studentId: student),
      repository: ReminderRepository(target: target), defaults: defaults)
  }
  let first = session(for: student)
  await first.load()
  #expect(first.list?.target == target)
  first.dismissReminder(for: target.competitionDate)
  #expect(session(for: student).dismissed == [target.competitionDate])
  #expect(session(for: UUID()).dismissed.isEmpty)
}

private struct ReminderRepository: MeetResultRepository {
  let target: MeetTarget
  func meetResults() async throws -> MeetResultList { MeetResultList(items: [], target: target) }
  func meetResult(id: UUID) async throws -> MeetResultDetail {
    throw FixtureError.unexpectedRequest
  }
  func saveMeet(_ request: MeetResultRequest, id: UUID?) async throws -> MeetResultDetail {
    throw FixtureError.unexpectedRequest
  }
  private enum FixtureError: Error { case unexpectedRequest }
}

import CoreModels
import Foundation
import RepositoryContracts
import Testing

@testable import StudentKit

private actor CalendarPlanFixture: StudentPlanRepository, StudentTrainingLogRepository {
  let current: StudentPlanView
  let next: StudentPlanView
  var offline = false
  private(set) var requests = 0

  init(date: Date) {
    let cycle = UUID()
    let later = date.addingTimeInterval(7 * 86400)
    let plan = StudentPlanView(
      cycleID: UUID(), weekIndex: 1, startDate: later,
      days: [StudentPlanDay(id: UUID(), date: later, exercises: [])])
    next = plan
    current = StudentPlanView(
      cycleID: cycle,
      handoff: .init(
        currentPlanID: cycle,
        plans: [
          .init(
            id: plan.cycleID, name: "B", weeks: 1, completedTrainingDays: 0,
            totalTrainingDays: 1, status: .upcoming)
        ]),
      weekIndex: 1, startDate: date, days: [StudentPlanDay(id: UUID(), date: date, exercises: [])])
  }

  func goOffline() { offline = true }
  func fetchCurrentPlan(studentID: UUID) throws -> StudentPlanView? {
    requests += 1
    if offline { throw URLError(.notConnectedToInternet) }
    return current
  }

  func fetchCycleDays(studentID: UUID) -> [StudentPlanDay] { current.days }
  func fetchPlan(id: UUID, studentID: UUID) async throws -> StudentPlanView? {
    requests += 1
    return id == next.cycleID ? next : nil
  }

  func recordSet(_ log: StudentSetLog) -> StudentSetLog { log }
  func fetchLogs(studentID: UUID, in dateRange: ClosedRange<Date>) -> [StudentSetLog] { [] }
  func fetchLogsForExercise(studentID: UUID, planExerciseID: UUID) -> [StudentSetLog] { [] }
}

@MainActor
struct StudentCalendarLoadingTests {
  let student = UUID()
  let date = Date(timeIntervalSince1970: 1_796_601_600)

  @Test func offlineFirstCalendarFallsBackToGrowthData() async {
    let source = CalendarPlanFixture(date: date)
    let model = TrainingHistoryViewModel(plans: source, logs: source)
    await model.load(studentID: student)
    await source.goOffline()
    await model.load(studentID: student, includeCalendar: true)
    #expect(model.calendarData?.sessions.count == 1)
  }

  @Test func calendarIncludesHandoffWithoutChangingGrowthWeeks() async throws {
    let source = CalendarPlanFixture(date: date)
    let model = TrainingHistoryViewModel(plans: source, logs: source)
    await model.load(studentID: student, includeCalendar: true)
    let data = try #require(model.calendarData)
    let sessions = data.sessions.values.flatMap { $0 }
    #expect(sessions.count == 2)
    #expect(sessions.allSatisfy { $0.number == 1 && $0.state == .pending })
    guard case .loaded(let weeks, _) = model.state else {
      Issue.record("Missing weeks")
      return
    }
    #expect(weeks.flatMap(\.days).count == 1)
  }

  @Test func unboundDoesNotRequestFormerCoachPlans() async {
    let source = CalendarPlanFixture(date: date)
    let model = TrainingHistoryViewModel(plans: source, logs: source, personalHistoryOnly: true)
    await model.load(studentID: student, includeCalendar: true)
    #expect(await source.requests == 0)
    #expect(model.calendarData?.sessions.isEmpty == true)
  }
}

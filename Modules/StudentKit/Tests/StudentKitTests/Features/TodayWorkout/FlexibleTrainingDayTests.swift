import CoreModels
import Foundation
import Testing

@testable import StudentKit

@Test(arguments: [false, true])
@MainActor func finishLaterTodayRedatesYesterdayInputOnlyWhenGivenAResult(queued: Bool)
  async throws
{
  let student = StudentDemoSeed.studentID
  let now = try Date("2026-12-25T04:00:00Z", strategy: .iso8601)
  let day = StudentAddedTestPlan.unsettledDemo().days[0]
  let plan = StudentPlanView(cycleID: UUID(), weekIndex: 1, startDate: now, days: [day])
  let plans = InMemoryStudentPlanRepository(
    store: TestStudentPlanStore(seed: [student: plan]), now: { now })
  let rows = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
  let logs = InMemoryStudentTrainingLogRepository(
    seed: rows.prefix(2).enumerated().map { index, row in
      TodayWorkoutViewModel.makeLog(
        from: row, studentID: student, completed: index == 0, failed: false,
        loggedAt: now.addingTimeInterval(-1), loggedDate: "2026-12-24")
    })
  let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) {
    .planned(try await logs.recordSet($0.plannedLog))
  }
  let model = TodayWorkoutViewModel(
    plans: plans, logs: logs, setSyncQueue: queued ? queue : nil,
    calendar: PlanCalendarDayIdentity.utcCalendar, now: { now })
  await model.load(dayID: day.id, studentID: student)
  await model.requestFinish()
  await model.confirmFinish(skipReminder: false, later: true)
  #expect(model.currentDay?.completedAt == now)
  #expect(model.currentDrafts?[1].loggedDate == "2026-12-24")
  #expect(await model.commitSet(rowIndex: 1, failed: queued))
  #expect(model.currentDrafts?[0].loggedDate == "2026-12-24")
  #expect(model.currentDrafts?[1].loggedDate == "2026-12-25")
  if queued { #expect(queue.records.last?.loggedDate == "2026-12-25") }
}

@Test func flexibleUndoAllowsLatestCompletionThreeDaysAgo() throws {
  let now = Date(timeIntervalSince1970: 1_800_001_000)
  let plan = StudentDemoSeed.makePlanView(today: now, todayOffset: 0)
  let day = try #require(plan.days.first)
    .replacingCompletion(completedAt: now.addingTimeInterval(-3 * 24 * 3600), source: "manual")

  #expect(FlexibleTrainingDay.canUndo(day.id, days: [day], now: now))
}

@Test(arguments: [
  (elapsed: 0.0, allowed: true),
  (elapsed: 601_200.0, allowed: true),  // 6 days 23 hours
  (elapsed: 604_799.0, allowed: true),  // 7 days minus 1 second
  (elapsed: 604_800.0, allowed: false),  // Exactly 7 days
  (elapsed: 604_860.0, allowed: false),  // 7 days plus 1 minute
  (elapsed: 691_200.0, allowed: false),  // 8 days
])
func flexibleUndoUsesRollingSevenDayWindow(elapsed: TimeInterval, allowed: Bool) throws {
  let now = Date(timeIntervalSince1970: 1_800_001_000)
  let plan = StudentDemoSeed.makePlanView(today: now, todayOffset: 0)
  let day = try #require(plan.days.first)
    .replacingCompletion(completedAt: now.addingTimeInterval(-elapsed), source: "manual")

  #expect(FlexibleTrainingDay.canUndo(day.id, days: [day], now: now) == allowed)
}

@Test func flexibleUndoRejectsEarlierCompletionWithinSevenDays() throws {
  let now = Date(timeIntervalSince1970: 1_800_001_000)
  let plan = StudentDemoSeed.makePlanView(today: now, todayOffset: 0)
  let first = try #require(plan.days.first)
    .replacingCompletion(completedAt: now.addingTimeInterval(-24 * 3600), source: "manual")
  let later = try #require(plan.days.last)
    .replacingCompletion(completedAt: now.addingTimeInterval(-3 * 24 * 3600), source: "manual")
  let days = [first, later]

  #expect(!FlexibleTrainingDay.canUndo(later.id, days: days, now: now))
  #expect(FlexibleTrainingDay.canUndo(first.id, days: days, now: now))
}

@Test func flexibleUndoRequiresACompletedDayInThePlan() throws {
  let now = Date(timeIntervalSince1970: 1_800_001_000)
  let plan = StudentDemoSeed.makePlanView(today: now, todayOffset: 0)
  let day = try #require(plan.days.first)
    .replacingCompletion(completedAt: nil, source: nil)

  #expect(!FlexibleTrainingDay.canUndo(day.id, days: [], now: now))
  #expect(!FlexibleTrainingDay.canUndo(day.id, days: [day], now: now))
  let completed = day.replacingCompletion(completedAt: now, source: "manual")
  #expect(!FlexibleTrainingDay.canUndo(UUID(), days: [completed], now: now))
}

@Test func flexiblePlanAllowsUnsettledDaysAcrossEveryWeek() throws {
  let plan = StudentDemoSeed.makePlanView(today: Date(), todayOffset: 0)
  for day in plan.days {
    #expect(
      FlexibleTrainingDay.canWrite(day, in: plan.days, now: Date.distantFuture)
        == (day.completedAt == nil))
  }
}

@Test @MainActor func finishLaterWritePolicyUsesGymDateAndOnlyPrescribedRows() throws {
  let calendar = PlanCalendarDayIdentity.utcCalendar
  let now = try Date("2026-12-25T03:59:59Z", strategy: .iso8601)
  let day = StudentAddedTestPlan.unsettledDemo().days[0]
  let old = day.replacingCompletion(completedAt: now.addingTimeInterval(-900_000), source: "manual")
  var row = try #require(TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []).first)
  func writable(_ target: StudentPlanDay, at time: Date) -> Bool {
    FlexibleTrainingDay.canWrite(target, in: [target], row: row, now: time, calendar: calendar)
  }
  #expect(writable(day, at: now))
  #expect(!FlexibleTrainingDay.canWrite(old, in: [old], now: now, calendar: calendar))
  #expect(writable(old, at: now))
  #expect(!writable(day.replacingCompletion(completedAt: now, source: "backfill"), at: now))
  row.isExtra = true
  #expect(!writable(old, at: now))
  row.isExtra = false
  row.completed = true
  row.loggedDate = "2026-12-23"
  #expect(!writable(old, at: now))
  #expect(writable(day.replacingCompletion(completedAt: now, source: "manual"), at: now))
  row.loggedDate = "2026-12-24"
  #expect(writable(old, at: now))
  #expect(!writable(old, at: now.addingTimeInterval(1)))
  row.filledBy = "hold"
  #expect(!writable(old, at: now))
}

import CoreModels
import Foundation
import Testing

@testable import StudentKit

struct PlanNoticeTests {
  let current = UUID()
  let next = UUID()

  func day(_ week: Int, _ weekday: Int, order: Int = 0, moved: Date? = nil) -> StudentPlanDay {
    StudentPlanDay(
      id: UUID(), weekNumber: week, dayOfWeek: weekday, sortOrder: order,
      date: Date(timeIntervalSince1970: 0), shiftedToDate: moved, exercises: [])
  }

  @Test func upgradeWithHistorySilentlyAcceptsEveryPublishedPlan() {
    let plans = [
      PlanNotice.Plan(id: current, name: "One", status: .current, days: [day(4, 5)]),
      PlanNotice.Plan(id: next, name: "Two", status: .upcoming, days: [day(1, 3)]),
    ]
    let result = PlanNotice.evaluate(record: nil, plans: plans, hasHistory: true)
    #expect(result.notice == nil)
    #expect(result.record[current]?.last == .init(day(4, 5)))
    #expect(result.record[next]?.last == .init(day(1, 3)))
  }
}

extension PlanNoticeTests {
  @Test func firstVisitOffersOnlyCurrentAndLeavesItPendingAcrossLaunches() {
    let plans = [
      PlanNotice.Plan(id: current, name: "One", status: .current, days: [day(1, 3)]),
      PlanNotice.Plan(id: next, name: "Two", status: .upcoming, days: [day(1, 4)]),
    ]
    let first = PlanNotice.evaluate(record: nil, plans: plans, hasHistory: false)
    #expect(first.record[current] == nil)
    #expect(first.record[next]?.last == .init(day(1, 4)))
    #expect(first.notice != nil)
    let reopened = PlanNotice.evaluate(record: first.record, plans: plans, hasHistory: false)
    #expect(reopened.notice == first.notice)
  }
}

extension PlanNoticeTests {
  @Test func newCyclePrecedesCoalescedExtensionAndAcceptanceIsPerPlan() throws {
    let original = PlanNotice.Plan(
      id: current, name: "Old", status: .current, days: [day(5, 3)])
    let baseline = PlanNotice.evaluate(record: nil, plans: [original], hasHistory: true)
    let extra = [day(5, 3, order: 1), day(5, 5), day(6, 2)]
    let plans = [
      PlanNotice.Plan(
        id: current, name: "Renamed", status: .current,
        days: [day(5, 3, moved: .distantFuture), day(4, 5)] + extra.reversed()),
      PlanNotice.Plan(id: next, name: "Next", status: .upcoming, days: [day(1, 2)]),
    ]
    let first = PlanNotice.evaluate(record: baseline.record, plans: plans, hasHistory: true)
    let newPlan = try #require(first.notice)
    #expect(newPlan.isUpcoming)
    #expect(newPlan.planID == next)
    #expect(newPlan.kind == .new)
    var accepted = first.record
    accepted[next] = newPlan.receipt
    let second = PlanNotice.evaluate(record: accepted, plans: plans, hasHistory: true)
    #expect(second.notice?.days == extra)
    #expect(second.notice?.kind == .extended)
    accepted[current] = second.notice?.receipt
    #expect(PlanNotice.evaluate(record: accepted, plans: plans, hasHistory: true).notice == nil)
  }
}

extension PlanNoticeTests {
  @Test func onlyChangesBeyondTheLiveTailMatter() {
    let old = day(5, 7)
    func evaluate(_ days: [StudentPlanDay], _ record: PlanNotice.Record?) -> (
      notice: PlanNotice?, record: PlanNotice.Record
    ) {
      PlanNotice.evaluate(
        record: record, plans: [.init(id: current, name: "Old", status: .current, days: days)],
        hasHistory: true)
    }
    let original = evaluate([day(5, 2), old], nil)
    let edited = evaluate(
      [day(5, 2, moved: .distantFuture), day(5, 6), day(5, 7, moved: .distantPast)],
      original.record)
    #expect(edited.notice == nil)
    let shorter = evaluate([day(5, 2)], edited.record)
    #expect(shorter.record[current]?.last == .init(day(5, 2)))
    let restored = evaluate([day(5, 2), old], shorter.record)
    #expect(restored.notice?.kind == .partial)
    #expect(restored.notice?.days == [old])
    let removed = evaluate([], original.record)
    #expect(evaluate([old], removed.record).notice?.days == [old])
  }

  @Test func neverOffersPastOrFinishedPlans() {
    let finished = day(3, 5).replacingCompletion(completedAt: .distantPast, source: "manual")
    let plans = [
      PlanNotice.Plan(id: current, name: "Past", status: .past, days: [day(1, 1)]),
      PlanNotice.Plan(id: next, name: "Done", status: .current, days: [finished]),
    ]
    #expect(PlanNotice.evaluate(record: [:], plans: plans, hasHistory: false).notice == nil)
  }
}

extension PlanNoticeTests {
  @Test func nonContiguousWeeksWrapAndUseEffectiveDates() throws {
    let baseline = PlanNotice.evaluate(
      record: nil, plans: [.init(id: current, name: "A", status: .current, days: [day(1, 1)])],
      hasHistory: true)
    let dates = (0..<8).map { day(5, 2, order: $0, moved: .distantFuture) }
    let plan = PlanNotice.Plan(
      id: current, name: "A", status: .current,
      days: dates + [day(7, 1), day(9, 1), day(10, 1)])
    let result = PlanNotice.evaluate(record: baseline.record, plans: [plan], hasHistory: true)
    let notice = try #require(result.notice)
    let copy = PlanNoticeText(notice, coach: "  ", locale: Locale(identifier: "zh-Hans"))
    #expect(copy.title == "教练写好了后面的训练")
    #expect(copy.summary == "A · 新增 W5、W7、W9、W10 · 11 节")
    #expect(copy.more == "还有 W9–W10")
    #expect(copy.rows.map { $0.dates.count } == [7, 1, 1])
    #expect(copy.rows.first?.dates.first == .distantFuture)
  }

  @Test func partialWeekEnglishUsesTheSingular() throws {
    let prior = day(1, 1)
    let plan = PlanNotice.Plan(
      id: current, name: "A", status: .current, days: [prior, day(1, 3)])
    let result = PlanNotice.evaluate(
      record: [current: .init(last: .init(prior), count: 1, updatedAt: nil)],
      plans: [plan], hasHistory: false)
    let notice = try #require(result.notice)
    let copy = PlanNoticeText(notice, coach: nil, locale: Locale(identifier: "en"))
    #expect(copy.summary == "A · 1 session added to W1")
    #expect(copy.toast == "Accepted. 1 session added to W1")
  }

  @Test func summaryAloneNeverTurnsAnInsertionIntoATail() {
    let prior = PlanNotice.Receipt(last: nil, count: 2, throughWeek: 1, updatedAt: nil)
    let plan = PlanNotice.Plan(
      id: current, name: "A", status: .current, days: [day(1, 1), day(1, 2), day(1, 3)])
    let result = PlanNotice.evaluate(
      record: [current: prior], plans: [plan], hasHistory: true)
    #expect(result.notice == nil)
    #expect(result.record[current]?.last == .init(day(1, 3)))
  }
}

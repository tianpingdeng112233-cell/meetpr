import Foundation
import Testing

@testable import StudentKit

private func result(
  _ date: String, total: String?, points: String? = nil, equipment: MeetEquipment = .raw
) -> MeetResultSummary {
  MeetResultSummary(
    id: UUID(), name: "Meet", meetDate: date, federation: "IPF", weightClass: "76",
    equipment: equipment, place: nil, entryMode: .best, squatBestKg: nil, benchBestKg: nil,
    deadliftBestKg: nil, totalKg: total, glPoints: points, isTotalPr: false)
}

@Test func totalTrendKeepsEligibleResultsInDateOrderAndMarksEarliestMaximum() {
  let first = result("2025-11-01", total: "512.50")
  let dip = result("2026-03-22", total: "480")
  let tied = result("2026-12-05", total: "512.5")
  let meets = [
    tied, result("2026-02-01", total: nil), dip,
    result("2026-04-01", total: "615", equipment: .equipped), first,
  ]
  let trend = MeetTrend(meets, metric: .total)
  #expect(trend.isVisible)
  #expect(trend.points.map(\.id) == [first.id, dip.id, tied.id])
  #expect(trend.points.map(\.value) == [512.5, 480, 512.5])
  #expect(trend.maximumID == first.id)
}

@Test func trendUsesSelectedMetricForEligibilityMaximumAndScrollThreshold() {
  let first = result("2025-11-11", total: "480", points: "101.20")
  let last = result("2026-12-05", total: "510", points: "96.3")
  let older = (1...4).map { result("2025-0\($0)-01", total: "475") }
  let meets = [last, first] + older
  #expect(MeetTrend(meets, metric: .total).isScrollable)
  #expect(!MeetTrend(Array(meets.dropLast()), metric: .total).isScrollable)
  let trend = MeetTrend(
    meets + [
      result(
        "2026-12-01", total: "600", points: "140",
        equipment: .equipped)
    ], metric: .glPoints)
  #expect(trend.showsMetricPicker)
  #expect(trend.points.map(\.id) == [first.id, last.id])
  #expect(trend.points.map(\.value) == [101.2, 96.3])
  #expect(trend.maximumID == first.id)
  #expect(!trend.isScrollable)
}

@Test func sparseTrendHidesCardOrFallsBackToTotal() {
  let first = result("2026-06-14", total: "480", points: "96.3")
  let second = result("2026-12-05", total: "490")
  let equipped = result("2026-10-01", total: "550", points: "110", equipment: .equipped)
  for meets in [[], [first], [equipped], [first, equipped]] {
    #expect(!MeetTrend(meets, metric: .total).isVisible)
  }
  let trend = MeetTrend([first, second, equipped], metric: .glPoints)
  #expect(trend.isVisible)
  #expect(!trend.showsMetricPicker)
  #expect(trend.metric == .total)
  #expect(trend.points.map(\.value) == [480, 490])
}

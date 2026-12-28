import Foundation

struct MeetTrend: Sendable {
  enum Metric: Sendable {
    case total
    case glPoints
  }

  struct Point: Identifiable, Sendable {
    let meet: MeetResultSummary
    let value: Double

    var id: UUID { meet.id }
  }

  let metric: Metric
  let points: [Point]
  let maximumID: UUID?
  let isVisible: Bool
  let showsMetricPicker: Bool
  var isScrollable: Bool { points.count > 5 }

  init(_ meets: [MeetResultSummary], metric requested: Metric) {
    let raw = meets.filter { $0.meetEvent == .threeLift && $0.equipment == .raw }.sorted {
      $0.meetDate < $1.meetDate
    }
    func series(_ key: KeyPath<MeetResultSummary, String?>) -> [Point] {
      raw.compactMap { meet in
        guard let value = meet[keyPath: key].flatMap(Double.init), value.isFinite else {
          return nil
        }
        return Point(meet: meet, value: value)
      }
    }

    let totals = series(\.totalKg)
    let scores = series(\.glPoints)
    isVisible = totals.count >= 2
    showsMetricPicker = isVisible && scores.count >= 2
    metric = showsMetricPicker ? requested : .total
    points = metric == .total ? totals : scores
    let maximum = points.map(\.value).max()
    maximumID = points.first { $0.value == maximum }?.id
  }
}

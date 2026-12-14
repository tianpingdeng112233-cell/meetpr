import CoreModels
import Foundation

struct CalendarLoadChange: Sendable {
  let first: Double?
  let last: Double?
  var delta: Double? {
    guard let first, let last else { return nil }
    return last - first
  }
}

struct CalendarReport: Sendable {
  struct Bucket: Identifiable, Sendable {
    let id: Date
    let end: Date
    var volume: Decimal = 0
    var videos = 0
    var videoIncomplete = false
    var videoText: String { CalendarReport.videoLabel(videos, incomplete: videoIncomplete) }
    var durations = [Double]()
    var averageMinutes: Int? { CalendarReport.average(durations) }
  }
  let buckets: [Bucket]
  let lifts: [CalendarLoadChange]
  var volume: Decimal { buckets.reduce(0) { $0 + $1.volume } }
  var videos: Int { buckets.reduce(0) { $0 + $1.videos } }
  var videoIncomplete: Bool { buckets.contains(where: \.videoIncomplete) }
  var videoText: String { Self.videoLabel(videos, incomplete: videoIncomplete) }

  private static func videoLabel(_ count: Int, incomplete: Bool) -> String {
    guard incomplete else { return String(count) }
    return count > 0 ? "≥\(count)" : "—"
  }

  var averageMinutes: Int? { Self.average(buckets.flatMap(\.durations)) }
  var total: CalendarLoadChange {
    guard lifts.allSatisfy({ $0.delta != nil }) else { return .init(first: nil, last: nil) }
    return CalendarLoadChange(
      first: lifts.compactMap(\.first).reduce(0, +), last: lifts.compactMap(\.last).reduce(0, +))
  }

  private static func average(_ values: [Double]) -> Int? {
    guard !values.isEmpty else { return nil }
    return max(1, Int((values.reduce(0, +) / Double(values.count)).rounded()))
  }
}

extension StudentCalendarData {
  func report(
    for date: Date, yearly: Bool, videos: [StudentVideo] = [], local: [VideoAttachment] = [],
    points: [E1RMHistoryPoint] = [], videosLoaded: Bool = true
  ) -> CalendarReport {
    guard let period = calendar.dateInterval(of: yearly ? .year : .month, for: date)
    else { return CalendarReport(buckets: [], lifts: []) }
    let range = period.start..<period.end
    // The remote wall returns the newest 100 ready videos, without pagination.
    let oldest = videos.count == 100 ? videos.map(\.createdAt).min() : nil
    var uploads = [UUID: Date]()
    for video in videos { uploads[video.id] = video.createdAt }
    for item in local where item.status == .uploaded {
      if let confirmed = item.uploadedAt { uploads[item.remoteAttachmentID ?? item.id] = confirmed }
    }

    var buckets: [CalendarReport.Bucket] = []
    var start = period.start
    while start < period.end,
      let interval = calendar.dateInterval(of: yearly ? .month : .weekOfYear, for: start)
    {
      let end = min(interval.end, period.end)
      guard end > start else { break }
      let bucketRange = start..<end
      var bucket = CalendarReport.Bucket(
        id: start, end: calendar.date(byAdding: .day, value: -1, to: end) ?? start)
      bucket.videoIncomplete = !videosLoaded || oldest.map { start <= $0 } == true
      bucket.videos = uploads.values.filter { bucketRange.contains($0) }.count
      for (day, entries) in sessions where bucketRange.contains(day) {
        bucket.volume += entries.reduce(0) { $0 + $1.volume }
        let complete = entries.filter { $0.state == .done }
        if let duration = CalendarSession.duration(
          complete.flatMap(\.sets), on: day, calendar: calendar)
        {
          bucket.durations.append(duration)
        }
      }
      buckets.append(bucket)
      start = end
    }
    let lifts = LiftFamily.allCases.map { family -> CalendarLoadChange in
      let trusted = E1RMSeries.trustedEligibleRaw(
        points: points.filter {
          $0.family == family && range.contains($0.computedAt)
            && !excludedEstimateLogs.contains($0.setLogId)
        },
        family: family)
      let days = E1RMSeries.dailyBestEligible(points: trusted, family: family, calendar: calendar)
      return CalendarLoadChange(
        first: days.first?.e1RMKg, last: days.count > 1 ? days.last?.e1RMKg : nil)
    }
    return CalendarReport(buckets: buckets, lifts: lifts)
  }
}

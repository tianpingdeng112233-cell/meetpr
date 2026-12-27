import Foundation
import Networking

final class SelfHomeData: Sendable {
  let version: Int
  let today: String
  let weekCount: Int
  let latestByDay: [String: SelfWorkout]
  let latest: [String: SelfWorkout]
  let days: [SelfDayDTO]
  let trend: SelfTrendData
  let totalPlot: SelfPlot?

  init(ledger: SelfLedger, today: String, version: Int) {
    self.version = version
    self.today = today
    let history = ledger.history
    let monday = SelfClock.monday(today)
    weekCount = history.count { $0.day >= monday && $0.day <= today }
    days = ledger.playDays(from: history)
    latestByDay = Dictionary(history.map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first })
    latest = Dictionary(
      history.map { (ledger.title($0), $0) }, uniquingKeysWith: { first, _ in first })
    trend = SelfTrendData(ledger: ledger, kind: .e1rm, today: today, history: history)
    let series = trend.series(nil, after: SelfClock.offset(today, by: -84))
    totalPlot = series.count > 1 ? SelfPlot(series, today: series.last?.day ?? today) : nil
  }
}

extension SelfTrainStore {
  func home(on today: String) -> SelfHomeData {
    if let homeCache, homeCache.version == performanceVersion, homeCache.today == today {
      return homeCache
    }
    let result = SelfHomeData(ledger: ledger, today: today, version: performanceVersion)
    homeCache = result
    return result
  }
}

extension SelfLedger {
  var playDays: [SelfDayDTO] { playDays(from: history) }

  func playDays(from history: [SelfWorkout]) -> [SelfDayDTO] {
    var seen = Set(days.map(\.name))
    var derived: [SelfDayDTO] = []
    for workout in history {
      let name = title(workout)
      let family = workout.exercises.first.flatMap { catalog[$0.id]?.mainLiftFamily }
      guard !workout.name.isEmpty || family != nil, seen.insert(name).inserted else { continue }
      derived.append(
        SelfDayDTO(
          id: workout.id, name: name, position: 0,
          exerciseIds: workout.exercises.map(\.id)))
    }
    return days
      + derived.reversed().enumerated().map { index, day in
        var item = day
        item.position = days.count + index
        return item
      }
  }
}

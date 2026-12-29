import Foundation

extension BarSpeedResult {
  func frame(at time: Double) -> Frame? {
    var low = 0
    var high = frames.count
    while low < high {
      let middle = (low + high) / 2
      if frames[middle].time <= time { low = middle + 1 } else { high = middle }
    }
    guard low > 0 else { return nil }
    return frames[..<low].last(where: \.valid)
  }

  func fill(at time: Double) -> Double {
    guard let index = reps.lastIndex(where: { $0.bottom <= time }) else { return 0 }
    let rep = reps[index]
    if time >= rep.top {
      if index == reps.count - 1 || time <= rep.top + 1.3 { return 1 }
      return max(0, (rep.top + 1.6 - time) / 0.3)
    }
    guard let bottom = frame(at: rep.bottom), let top = frame(at: rep.top),
      let current = frame(at: time), bottom.y > top.y
    else { return 0 }
    return min(1, max(0, (bottom.y - current.y) / (bottom.y - top.y)))
  }
}

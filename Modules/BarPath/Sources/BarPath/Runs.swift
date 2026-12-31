import Foundation

extension Signal {
  /// buildRuns
  func buildRuns() throws -> [Run] {
    var runs: [Run] = []
    var state = 0
    var first = 0
    for index in velocity.indices {
      if index.isMultiple(of: 1024) { try Task.checkCancellation() }
      var next = state
      if state == 0 {
        if velocity[index] <= -vOn { next = -1 } else if velocity[index] >= vOn { next = 1 }
      } else if state == -1 {
        if velocity[index] > -vOff { next = 0 }
      } else if velocity[index] < vOff {
        next = 0
      }
      if next != state {
        if index > first { runs.append(Run(dir: state, first: first, last: index - 1)) }
        state = next
        first = index
      }
    }
    runs.append(Run(dir: state, first: first, last: times.count - 1))
    return runs
  }

  /// observedPause
  func observedPause(_ run: Run, _ dir: Int) -> Double? {
    let outgoing = run.first
    let returning = run.last
    let mid = (times[outgoing] + times[returning]) / 2
    let left = blocks.left[outgoing]
    let right = blocks.right[outgoing]
    if returning - outgoing < 4 || returning + 1 > right || outgoing - 1 < left { return nil }
    var lower = outgoing
    var upper = returning
    while lower < returning && times[lower] - times[outgoing] < 0.025 { lower += 1 }
    while upper > outgoing && times[returning] - times[upper] < 0.025 { upper -= 1 }
    if upper - lower < 3 || times[upper] - times[lower] < 0.10 { return nil }
    let tol = max(0.0002, min(0.0006, 3 * sigma))
    if raw[argExtreme(raw, lower, upper, true)] - raw[argExtreme(raw, lower, upper, false)] > tol {
      return nil
    }
    /// edge
    func edge(_ index: Int, _ step: Int) -> Double? {
      let start = nearestTimeIndex(index, mid)
      var pos = start
      var axis: [Double] = []
      var positions: [Double] = []
      while pos >= left && pos <= right && Double(step) * (times[pos] - times[index]) <= 0.15 {
        axis.append(Double(step) * (times[pos] - times[index]))
        positions.append(Double(dir * step) * (raw[pos] - raw[start]))
        pos += step
      }
      pos -= step
      let noise = max(0.0003, 2 * sigma)
      guard axis.count >= 6, !gaps.missingBetween(times[min(start, pos)], times[max(start, pos)]),
        let fit = fitShoulder(axis, positions, .ordinary), abs(fit.turn) <= 0.06,
        fit.loss <= Double(axis.count) * (noise * noise)
      else { return nil }
      return times[index] + Double(step) * fit.turn
    }
    guard let start = edge(outgoing, -1), let end = edge(returning, 1) else { return nil }
    return end - start
  }

  /// mergeSameDirection
  func mergeSameDirection(_ runs: [Run]) throws -> [Run] {
    var runs = runs
    var changed = true
    while changed {
      try Task.checkCancellation()
      changed = false
      for pos in stride(from: 1, to: runs.count - 1, by: 1) {
        if pos.isMultiple(of: 128) { try Task.checkCancellation() }
        let run = runs[pos]
        let prev = runs[pos - 1]
        let next = runs[pos + 1]
        if run.dir != 0 || prev.dir == 0 || prev.dir != next.dir { continue }
        var duration = times[run.last] - times[run.first]
        let disp = abs(levels[run.last] - levels[run.first])
        if abs(duration - Constants.tMerge) <= 0.065, disp < Constants.dMerge,
          blocks.right[prev.last] >= next.first,
          times[run.first] - times[prev.last] <= 0.10, times[next.first] - times[run.last] <= 0.10,
          !gaps.missingBetween(times[prev.last], times[next.first]),
          let observed = observedPause(run, prev.dir)
        {
          if observed < Constants.tMerge - 0.0025 {
            duration = observed
          } else if observed >= Constants.tMerge - 0.002 {
            duration = max(Constants.tMerge, observed)
          }
        }
        if duration < Constants.tMerge && disp < Constants.dMerge {
          runs.replaceSubrange(
            (pos - 1)...(pos + 1), with: [Run(dir: prev.dir, first: prev.first, last: next.last)])
          changed = true
          break
        }
      }
    }
    return runs
  }

  /// findHomeLevel
  func findHomeLevel() throws -> Double {
    let lower = levels.min() ?? 0
    let upper = levels.max() ?? 0
    let range = upper - lower
    if range <= 1e-9 { return lower }
    var points: [(y: Double, weight: Double)] = []
    for index in times.indices {
      if index.isMultiple(of: 1024) { try Task.checkCancellation() }
      var interval = 0.0
      if blocks.left[index] < index { interval += times[index] - times[index - 1] }
      if blocks.right[index] > index { interval += times[index + 1] - times[index] }
      if interval > 0 { points.append((levels[index], interval / 2)) }
    }
    if points.isEmpty { return levels[0] }
    points.sort { $0.y < $1.y }
    let width = min(range / 4, max(Constants.dMerge, 2 * max(2 * sigma, 0.005), range / 100))
    var start = 0
    var total = 0.0
    var sum = 0.0
    var best = 0.0
    var home = lower
    for point in points {
      try Task.checkCancellation()
      total += point.weight
      sum += point.y * point.weight
      while point.y - points[start].y > width + 1e-12 {
        let drop = points[start]
        start += 1
        total -= drop.weight
        sum -= drop.y * drop.weight
      }
      if total > best + 1e-12 {
        best = total
        home = sum / total
      }
    }
    return home
  }

  /// roundTripHome
  func roundTripHome(_ runs: [Run]) -> Double? {
    let last = times.count - 1
    if incompleteRaw || blocks.right[0] != last || !gaps.gapTimes.isEmpty || !gaps.holes.isEmpty {
      return nil
    }
    let outgoing = runs[0]
    let returning = runs[1]
    if outgoing.dir != -returning.dir || outgoing.last > returning.first
      || abs(levels[outgoing.last] - levels[returning.first]) > Constants.dMerge
      || abs(levels[outgoing.last] - levels[outgoing.first]) < Constants.romMinM
      || abs(levels[returning.last] - levels[returning.first]) < Constants.romMinM
    {
      return nil
    }
    var turn = outgoing.last
    for cursor in stride(from: outgoing.last + 1, through: returning.first, by: 1)
    where Double(outgoing.dir) * (raw[cursor] - raw[turn]) > 0 { turn = cursor }
    if abs(raw[turn] - levels[outgoing.last]) > Constants.dMerge
      || abs(raw[turn] - levels[returning.first]) > Constants.dMerge
    {
      return nil
    }
    guard restedAtTurn(outgoing.last, returning.first, turn) else { return nil }
    return homeSupport(outgoing, returning, turn)
  }
  /// roundTripHome: require observed rest near the reversal.
  private func restedAtTurn(_ first: Int, _ last: Int, _ turn: Int) -> Bool {
    var rested = false
    for cursor in first...last where abs(velocity[cursor]) <= Constants.stillSpeed {
      if abs(raw[cursor] - raw[turn]) > 0.005 { return false }
      rested = true
    }
    return rested
  }
  /// roundTripHome: check both ends against one common home level.
  private func homeSupport(_ outgoing: Run, _ returning: Run, _ turn: Int) -> Double? {
    let last = times.count - 1
    var low = Double.infinity
    var high = -Double.infinity
    for sign in [1, -1] {
      let edge = sign == 1 ? 0 : last
      let stop = sign == 1 ? outgoing.first : returning.last
      var supported = false
      var furthest = -Double.infinity
      for index in stride(from: edge, through: turn, by: sign) {
        let pos = Double(outgoing.dir) * raw[index]
        if !pos.isFinite || furthest - pos > 0.005 { return nil }
        furthest = max(furthest, pos)
        if !supported {
          if index == stop || abs(velocity[index]) > Constants.stillSpeed { return nil }
          low = min(low, raw[index])
          high = max(high, raw[index])
          supported =
            abs(index - edge) >= 4
            && Double(sign) * (times[index] - times[edge]) >= Constants.windowSeconds
              - Constants.clockEpsilon
        }
      }
      if !supported || high - low > 0.005 { return nil }
    }
    let level = (low + high) / 2
    if abs(levels[outgoing.first] - level) > Constants.dMerge
      || abs(levels[returning.last] - level) > Constants.dMerge
    {
      return nil
    }
    return level
  }
}

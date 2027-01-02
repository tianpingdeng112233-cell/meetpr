import Foundation

struct Phase {
  var first, last: Int
  var start, end: Turn
  var travel: Double { end.y - start.y }
  var duration: Double { end.time - start.time }
  var mean: Double { travel / duration }
}

/// travelAsymmetry
func travelAsymmetry(eccentric: Double, concentric: Double) -> Double {
  abs(eccentric - concentric) / max(eccentric, concentric)
}

extension Signal {
  /// firstSustainedStart
  func firstSustainedStart(_ loIndex: Int, _ hiIndex: Int) -> Int? {
    var start: Int?
    for index in loIndex...hiIndex {
      if velocity[index] >= Constants.deviceOn {
        if start == nil { start = index }
        if let start, times[index] - times[start] >= Constants.deviceSustainSeconds { return start }
      } else {
        start = nil
      }
    }
    return nil
  }

  /// lastSustainedEnd
  func lastSustainedEnd(_ loIndex: Int, _ hiIndex: Int) -> Int? {
    var start: Int?
    var best: Int?
    for index in loIndex...hiIndex {
      if velocity[index] >= Constants.deviceOff {
        if start == nil { start = index }
      } else {
        if let start, times[index - 1] - times[start] >= Constants.deviceSustainSeconds {
          best = index - 1
        }
        start = nil
      }
    }
    if let start, times[hiIndex] - times[start] >= Constants.deviceSustainSeconds { best = hiIndex }
    return best
  }

  /// rampEdge
  func rampEdge(_ edge: Turn, _ turn: Turn?, _ sign: Double, _ threshold: Double) -> Turn {
    guard let turn, turn.mode == "asymmetric",
      let curve = sign > 0 ? turn.rightCurve : turn.leftCurve
    else { return edge }
    let interval = threshold / (2 * curve)
    let time = turn.time + interval * sign
    guard interval > 0, interval <= Constants.deviceSustainSeconds,
      abs(time - edge.time) <= Constants.deviceSustainSeconds
    else { return edge }
    return Turn(time: time, y: turn.y + sign * curve * interval * interval)
  }

  /// thresholdEdge
  func thresholdEdge(_ index: Int, _ cursor: Int, _ threshold: Double) -> Turn {
    let edge = Turn(time: times[index], y: levels[index])
    let interval = times[cursor] - times[index]
    guard velocity[cursor] < threshold, velocity[index] > threshold, abs(interval) > 0,
      abs(interval) <= Constants.halfWindow,
      !gaps.gapTimes.contains(where: { ($0 - times[index]) * ($0 - times[cursor]) <= 0 })
    else { return edge }
    let unit = (velocity[index] - threshold) / (velocity[index] - velocity[cursor])
    let value = 1 - unit
    let move =
      unit * unit * (1 + 2 * value) * (levels[cursor] - levels[index]) + interval * unit * value
      * (value * velocity[index] - unit * velocity[cursor])
    return Turn(time: times[index] + unit * interval, y: levels[index] + move)
  }

  /// computeRepMetrics: device threshold window
  func deviceWindow(_ phase: Phase, _ bottom: Turn?, _ top: Turn?, _ upFirst: Bool, _ trimmed: Bool)
    -> Phase?
  {
    let first = phase.first
    let last = phase.last
    let initial = firstSustainedStart(first, last)
    let final = lastSustainedEnd(first, last)
    let sustained = initial != nil && final != nil && (final ?? first) > (initial ?? last)
    var start = initial ?? first
    var end = final ?? last
    if !sustained {
      start = first
      end = last
      while start < last && velocity[start] < Constants.deviceOn { start += 1 }
      while end > start && velocity[end] < Constants.deviceOff { end -= 1 }
    }
    guard end > start, times[end] - times[start] > 1e-9 else { return nil }
    var onset = thresholdEdge(start, sustained && start > 0 ? start - 1 : start, Constants.deviceOn)
    let extend = sustained && end + 1 < times.count && (!trimmed || end < last)
    var finish = thresholdEdge(end, extend ? end + 1 : end, Constants.deviceOff)
    if sustained {
      onset = rampEdge(onset, bottom, 1, Constants.deviceOn)
      finish = rampEdge(finish, top, -1, Constants.deviceOff)
    }
    if upFirst && onset.time < phase.start.time { onset = phase.start }
    if upFirst && finish.time > phase.end.time { finish = phase.end }
    guard finish.time > onset.time, finish.y > onset.y,
      !gaps.missingBetween(onset.time, finish.time)
    else { return nil }
    return Phase(first: start, last: end, start: onset, end: finish)
  }

  /// firstEquivalentPeak
  func firstEquivalentPeak(_ first: Int, _ peak: Int) -> (index: Int, rebound: Bool) {
    let tol = clamp(3 * sigma, 0.005, Constants.dMerge / 2)
    var trough = levels[peak]
    var minV = 0.0
    for cursor in stride(from: peak - 1, to: first, by: -1) {
      if times[peak] - times[cursor] > 0.5 { break }
      trough = min(trough, levels[cursor])
      minV = min(minV, velocity[cursor])
      if levels[cursor] >= levels[cursor - 1] && levels[cursor] > levels[cursor + 1]
        && levels[cursor] - trough >= max(0.003, 3 * sigma) && minV < -vOff
      {
        let rise = levels[peak] - levels[cursor]
        return (rise < tol && rise < levels[cursor] - trough ? cursor : peak, true)
      }
    }
    return (peak, false)
  }

  /// eccentricEdge
  func eccentricEdge(_ turn: Turn, _ index: Int, _ time: Double, _ dir: Int) -> Double {
    if turn.mode != "quiet" || Double(dir) * (times[index] - time) <= 0 { return time }
    let left = blocks.left[index]
    let right = blocks.right[index]
    let start = nearestTimeIndex(index, time)
    var cursor = start
    let tol = max(0.0005, min(0.001, 1.5 * sigma))
    while cursor >= left && cursor <= right && abs(times[cursor] - time) <= Constants.halfWindow
      && abs(raw[cursor] - turn.y) <= tol
    { cursor += dir }
    if cursor < left || cursor > right || abs(cursor - start) < 2 || dir * (cursor - index) <= 0
      || Double(dir) * (turn.y - raw[cursor]) <= tol
      || gaps.missingBetween(times[min(start, cursor)], times[max(start, cursor)])
    {
      return time
    }
    return times[cursor - dir]
  }

  /// lockoutTail
  func lockoutTail(_ phase: Phase, _ eccentric: Double, _ peak: Double) -> Int? {
    let start = phase.start.time
    let end = phase.end.time
    let last = phase.last
    if gaps.missingBetween(start, end) { return nil }
    let limit = max(vOff, peak * Constants.lockoutPeakRatio)
    let noise = max(0.0015, 3 * sigma)
    for index in (phase.first + 1)..<last {
      if times[index] >= end { break }
      let rise = levels[index] - phase.start.y
      let extra = phase.end.y - levels[index]
      if times[index] <= start || rise < eccentric * Constants.lockoutReturnRatio
        || velocity[index - 1] < limit
        || velocity[index] >= limit || extra > phase.travel * Constants.lockoutTravelRatio
        || extra / (end - times[index]) > Constants.lockoutMeanRatio * rise / (times[index] - start)
      {
        continue
      }
      if continuesAfter(index, phase, noise) { return index }
    }
    return nil
  }

  /// lockoutTail: verify that upward motion resumes after deceleration.
  private func continuesAfter(_ index: Int, _ phase: Phase, _ noise: Double) -> Bool {
    let last = phase.last
    let end = phase.end.time
    var cursor = index
    var high = raw[index]
    while cursor < last
      && times[cursor] - times[index] < Constants.halfWindow - Constants.clockEpsilon
    { cursor += 1 }
    if times[cursor] >= end || phase.end.y - levels[cursor] <= noise { return false }
    let deceleration = (velocity[index - 1] - velocity[index]) / (times[index] - times[index - 1])
    var continued =
      velocity[index] > 0 && deceleration * (times[cursor] - times[index]) > velocity[index]
    for pos in (index + 1)...last {
      if times[pos] > end { break }
      high = max(high, raw[pos])
      if high - raw[pos] > noise {
        continued = false
        break
      }
      if velocity[pos] > 0 && velocity[pos] >= velocity[pos - 1] { continued = true }
    }
    return continued
  }
  /// pullWindow: estimate speed in the centered moving window.
  private func pullSpeed(_ first: Int, _ last: Int) -> [Double] {
    let half = Constants.halfWindow
    var sumSq = 0.0
    for pos in (first + 1)...last {
      let measured = (raw[pos] - raw[pos - 1]) / (times[pos] - times[pos - 1])
      let residual = measured - (velocity[pos] + velocity[pos - 1]) / 2
      sumSq += residual * residual
    }
    let variance = sumSq / Double(last - first)
    let weight = 1 / (1 + variance / (Constants.pullNoiseMps * Constants.pullNoiseMps))
    var speed: [Double] = []
    var left = first
    var right = first
    for index in first...last {
      while left < index && times[index] - times[left] > half + Constants.clockEpsilon { left += 1 }
      while right < last && times[right + 1] - times[index] <= half + Constants.clockEpsilon {
        right += 1
      }
      let span = times[right] - times[left]
      var slope = span > 0 ? (levels[right] - levels[left]) / span : velocity[index]
      let center = clamp(times[index], times[first] + half, times[last] - half)
      let shift = center - (times[left] + times[right]) / 2
      if span > 0 && times[last] - times[first] >= 2 * half {
        slope += weight * shift * (velocity[right] - velocity[left]) / span
      }
      speed.append(slope)
    }
    return speed
  }
  /// pullWindow: connected interval above the pull threshold.
  private func sustainedPull(_ speed: [Double], _ first: Int, _ peak: Int) -> (Int, Int) {
    let last = first + speed.count - 1
    let limit = Constants.pullSpeed
    var lower = peak
    var upper = peak
    while lower > first && speed[lower - 1 - first] > limit { lower -= 1 }
    while upper < last && speed[upper + 1 - first] > limit { upper += 1 }
    return (lower, upper)
  }
  /// pullWindow: reconnect a sticking region only with supporting eccentric travel.
  private func pullBounds(_ speed: [Double], _ first: Int, _ phase: Phase, _ drop: Double?) -> (
    Int, Int
  )? {
    let last = first + speed.count - 1
    let limit = Constants.pullSpeed
    let start = phase.start
    let end = phase.end
    let peak = argExtreme(velocity, first, last, true)
    if speed[peak - first] <= limit { return nil }
    var (lower, upper) = sustainedPull(speed, first, peak)
    let reliable =
      drop.map {
        $0 > 0 && travelAsymmetry(eccentric: $0, concentric: phase.travel) <= Constants.eccAsymmetry
      } ?? false
    let floor = reliable ? end.y - (drop ?? 0) : start.y
    let band = max(Constants.dMerge, 3 * sigma)
    var index = lower - 1
    while index >= first {
      if speed[index - first] > limit && levels[index] > floor + band {
        if !reliable { return nil }
        lower = index
        while lower > first && speed[lower - 1 - first] > limit { lower -= 1 }
        index = lower
      }
      index -= 1
    }
    index = upper + 1
    while index <= last {
      if speed[index - first] > limit && levels[index] < end.y - band {
        if !reliable { return nil }
        upper = index
        while upper < last && speed[upper + 1 - first] > limit { upper += 1 }
        index = upper
      }
      index += 1
    }
    return (lower, upper)
  }
  /// pullWindow
  func pullWindow(_ phase: Phase, _ drop: Double?) -> Phase? {
    var first = phase.first
    var last = phase.last
    let start = phase.start
    let end = phase.end
    let half = Constants.halfWindow
    let limit = Constants.pullSpeed
    while first > 0 && times[first - 1] >= start.time { first -= 1 }
    while last + 1 < times.count && times[last + 1] <= end.time { last += 1 }
    while first < last && times[first] < start.time { first += 1 }
    if times[last] - end.time <= half || gaps.missingBetween(end.time, times[last]) {
      while last > first && times[last] > end.time { last -= 1 }
    }
    if last <= first { return nil }
    let speed = pullSpeed(first, last)
    guard let (lower, upper) = pullBounds(speed, first, phase, drop) else { return nil }
    /// edge
    func edge(_ loIndex: Int, _ hiIndex: Int) -> Turn {
      let unit =
        (speed[loIndex - first] - limit) / (speed[loIndex - first] - speed[hiIndex - first])
      return Turn(
        time: times[loIndex] + unit * (times[hiIndex] - times[loIndex]),
        y: levels[loIndex] + unit * (levels[hiIndex] - levels[loIndex]))
    }
    let onset = lower == first ? start : edge(lower, lower - 1)
    let finish = upper == last ? end : edge(upper, upper + 1)
    if finish.y - onset.y < Constants.romMinM || finish.time - onset.time < Constants.phaseMin {
      return nil
    }
    return Phase(first: lower, last: upper, start: onset, end: finish)
  }
}

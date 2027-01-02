import Foundation

extension Signal {
  /// isRackShift
  func isRackShift(_ peak: Int, _ stop: Int, _ span: Double, _ rise: Double, _ drop: Double) -> Bool
  {
    let shift = abs(horizontal[stop] - horizontal[peak])
    guard drop >= 0.5 * rise, rise > 0.005, rise < 0.25 * span, shift > max(0.2 * span, 1.5 * rise)
    else { return false }
    var length = 0.0
    for pos in peak..<stop { length += abs(horizontal[pos + 1] - horizontal[pos]) }
    return shift >= 0.8 * length
  }

  /// continuedFinish: find the later peak and preceding reversal.
  private func finishPeak(_ index: Int, _ main: Turn) -> FinishPeak? {
    let left = blocks.left[index]
    let right = blocks.right[index]
    let edge = main.turnBoundaryTime(false)
    let nearest = nearestTimeIndex(index, edge)
    if nearest <= left || nearest >= right || abs(times[nearest] - edge) > 0.05 { return nil }
    let anchor = min(index, nearest)
    var begin = anchor
    var end = anchor
    while begin > left && times[anchor] - times[begin - 1] <= 0.07 { begin -= 1 }
    while end < right && times[end + 1] - times[anchor] <= 2 * Constants.tMerge + 0.04 { end += 1 }
    let peak = argExtreme(raw, begin, end, true)
    if peak == right || peak - begin < 4 || times[peak] - edge < -0.25 { return nil }
    let tol = max(0.0015, 4 * sigma)
    var trough = peak
    var point = peak
    var pos = peak - 1
    while pos > left && times[peak] - times[pos] <= 2 * Constants.tMerge + 0.015 {
      if raw[pos] < raw[trough] { trough = pos }
      if raw[pos] >= raw[pos - 1] && raw[pos] > raw[pos + 1] && raw[pos] - raw[trough] >= tol {
        point = pos
        break
      }
      pos -= 1
    }
    if point == peak || times[peak] - times[point] < 0.12
      || times[trough] - times[point] > Constants.tMerge
      || times[point] - edge > 0.07 || (main.mode != "quiet" && edge - times[point] > 0.07)
    {
      return nil
    }
    return FinishPeak(peak: peak, trough: trough, point: point)
  }
  private struct FinishPeak { let peak, trough, point: Int }
  /// continuedFinish
  func continuedFinish(_ index: Int, _ main: Turn, _ bottom: Turn, _ ecc: Run?) -> Turn {
    guard let finish = finishPeak(index, main) else { return main }
    let peak = finish.peak
    let trough = finish.trough
    let point = finish.point
    let right = blocks.right[index]
    let gain = raw[peak] - raw[point]
    let drop = raw[point] - raw[trough]
    if gain <= max(0.005, 6 * sigma) || gain > Constants.dMerge || drop > Constants.dMerge
      || gaps.missingBetween(times[point], times[peak]) || !continuousTurn(point, peak)
    {
      return main
    }
    if let ecc, ecc.first < index {
      var early = peak
      while early < right && times[early + 1] - times[peak] <= Constants.tMerge { early += 1 }
      var stop = early
      while stop < right && times[stop + 1] - times[peak] <= 2 * Constants.tMerge { stop += 1 }
      if abs(horizontal[early] - horizontal[point]) > Constants.dMerge
        && !gaps.missingBetween(times[point], times[stop])
        && isRackShift(point, stop, raw[peak] - bottom.y, gain, raw[peak] - raw[stop])
      {
        guard let prior = measuredTurn(point, -1) else { return main }
        return Turn(time: prior.time, y: prior.y, mode: "asymmetric")
      }
    }
    return confirmFinish(peak, point, trough, main)
  }
  /// continuedFinish: verify the displacement after the trough.
  private func confirmFinish(_ peak: Int, _ point: Int, _ trough: Int, _ main: Turn) -> Turn {
    let right = blocks.right[peak]
    let tol = max(0.0015, 4 * sigma)
    let gain = raw[peak] - raw[point]
    let drop = raw[point] - raw[trough]
    var variation = 0.0
    for cursor in (point + 1)...peak {
      if abs(horizontal[cursor] - horizontal[point]) > Constants.dMerge { return main }
      if cursor > trough { variation += abs(raw[cursor] - raw[cursor - 1]) }
    }
    if variation > 1.5 * (gain + drop) { return main }
    var check = peak
    while check < right && times[check] - times[peak] < 0.12 { check += 1 }
    if check - peak < 2 || raw[peak] - raw[check] < tol
      || abs(horizontal[check] - horizontal[point]) > Constants.dMerge
    {
      return main
    }
    guard let turn = measuredTurn(peak, -1), turn.time > times[trough], turn.time < times[right],
      abs(turn.time - times[peak]) <= 0.055, turn.y - raw[point] >= 0.005,
      abs(turn.y - raw[peak]) <= tol
    else { return main }
    return Turn(time: turn.time, y: turn.y, mode: "asymmetric")
  }

  /// observedRackTurn
  func observedRackTurn(_ edge: Int, _ index: Int, _ atTime: Double) -> Bool {
    var idx = nearestTimeIndex(index, atTime)
    let left = blocks.left[index]
    while idx > left && times[idx - 1] >= atTime - Constants.halfWindow { idx -= 1 }
    while idx < edge && times[idx] <= atTime + Constants.halfWindow {
      defer { idx += 1 }
      if idx <= left || raw[idx] < raw[idx - 1] || raw[idx] <= raw[idx + 1]
        || abs(velocity[idx]) > vOff
      {
        continue
      }
      var cursor = idx
      var low = idx
      while cursor < edge && times[cursor + 1] - times[idx] <= Constants.halfWindow
        && abs(velocity[cursor + 1]) <= vOff
      {
        cursor += 1
        if raw[cursor] < raw[low] { low = cursor }
      }
      if times[cursor] - times[idx] < Constants.rackStopSeconds || low - idx < 2
        || levels[low] >= levels[idx]
        || raw[idx] - raw[low] <= motionFloor()
      {
        continue
      }
      var length = 0.0
      var pos = idx + 1
      while pos <= edge && times[pos] - times[idx] <= 2 * Constants.tMerge {
        length += abs(horizontal[pos] - horizontal[pos - 1])
        let shift = abs(horizontal[pos] - horizontal[idx])
        if pos >= cursor && shift > Constants.dMerge && shift >= 0.8 * length
          && !gaps.missingBetween(times[idx], times[pos])
        {
          return true
        }
        pos += 1
      }
    }
    return false
  }

  /// observedEdge
  func observedEdge(
    _ edge: Int, _ index: Int, _ turn: Turn, _ sign: Int, _ slow: Bool
  ) -> Bool {
    let dir = Double(sign)
    let atTime = turn.time
    if slow, let decision = slowEdge(edge, index, turn, sign) { return decision }
    let boundary = sign > 0 ? blocks.right[edge] : blocks.left[edge]
    let width = Constants.windowSeconds / 3
    var hasHistory = false
    var reverse = 0.0
    if edge != boundary && dir * (atTime - times[edge + sign]) > Constants.clockEpsilon
      && dir * (atTime - times[edge]) <= Constants.windowSeconds + width + Constants.clockEpsilon
    {
      var last = edge + sign
      while last != boundary && dir * (times[last + sign] - atTime) <= Constants.clockEpsilon {
        last += sign
      }
      reverse = dir * (raw[edge] - raw[last])
      let span = dir * (times[last] - times[edge])
      if abs(last - edge) >= 2 && span >= 0.06 - Constants.clockEpsilon {
        hasHistory = true
        if let trend = positionTrend(times, raw, edge, last, sigma),
          trend.slope > max(0.0001 / span, 2 * trend.uncertainty)
        {
          return false
        }
      }
    }
    if (times[index] - times[edge]) * dir > Constants.windowSeconds + Constants.clockEpsilon {
      return true
    }
    return edgeMotion(edge, turn, sign, hasHistory, reverse)
  }
  /// observedEdge: review slow travel, including rack turns.
  private func slowEdge(_ edge: Int, _ index: Int, _ turn: Turn, _ sign: Int) -> Bool? {
    let atTime = turn.time
    let level = turn.y
    let dir = Double(sign)
    if sign < 0 && observedRackTurn(edge, index, atTime) { return true }
    let band = max(0.0015, 3 * sigma)
    var furthest = -Double.infinity
    var peak = index
    for pos in stride(from: index, through: edge, by: -sign) {
      let beyond = dir * (level - levels[pos])
      if beyond < furthest - band { break }
      if sign < 0 && furthest - beyond > motionFloor()
        && movingBeforeTurn(peak, -1, times[peak], -1, pos)
      {
        break
      }
      if beyond > furthest { peak = pos }
      if beyond > band { return false }
      furthest = max(furthest, beyond)
    }
    return nil
  }
  /// observedEdge: compare adjacent windows near the boundary.
  private func edgeMotion(
    _ edge: Int, _ turn: Turn, _ sign: Int, _ hasHistory: Bool, _ reverse: Double
  ) -> Bool {
    let atTime = turn.time
    let level = turn.y
    let dir = Double(sign)
    let boundary = sign > 0 ? blocks.right[edge] : blocks.left[edge]
    let width = Constants.windowSeconds / 3
    var near = 0.0
    var far = 0.0
    var count = 0.0
    var size = 0.0
    var spread = 0.0
    var covered = 0.0
    var active = false
    for cursor in stride(from: edge, to: boundary, by: sign) {
      let interval = (times[cursor] - times[edge]) * dir
      if interval >= 2 * width - Constants.clockEpsilon { break }
      active = active || velocity[cursor] >= vOn
      if covered < width / 3 - Constants.clockEpsilon {
        spread = max(spread, abs(raw[cursor] - raw[edge]))
        covered = interval
      }
      if interval < width - Constants.clockEpsilon {
        near += raw[cursor]
        count += 1
      } else {
        far += raw[cursor]
        size += 1
      }
    }
    if count < 2 || size < 2 { return true }
    near /= count
    far /= size
    let tol = max(0.00075, 2 * sigma)
    if (far - near) * dir <= tol { return true }
    if !hasHistory && sigma >= 0.0001 && reverse <= 2 * sigma { return false }
    if spread < 0.0001 { return true }
    if (level - near) * dir > tol { return false }
    return (atTime - times[edge]) * dir > width + Constants.clockEpsilon
      || (active && velocity[edge] <= 0)
  }

  /// lockBeforeExit
  func lockBeforeExit(_ ecc: Run, _ con: Run) -> Run? {
    let right = blocks.right[con.first]
    guard right < con.last,
      gaps.exits.contains(where: { $0 > times[right] && $0 < times[right + 1] })
    else { return nil }
    var start = ecc.first
    while start > blocks.left[ecc.first] && times[ecc.first] - times[start - 1] <= 0.75 {
      start -= 1
    }
    let departure = levels[argExtreme(levels, start, ecc.first, true)]
    for idx in stride(from: right - 1, to: con.first, by: -1) {
      if times[right] - times[idx] > 0.75 { break }
      if velocity[idx] > vOff || velocity[idx - 1] <= vOff
        || abs(levels[idx] - departure) > Constants.dMerge
      {
        continue
      }
      var cursor = idx
      while cursor < right && velocity[cursor + 1] <= vOff { cursor += 1 }
      let peak = argExtreme(levels, idx - 1, cursor, true)
      if times[cursor] - times[idx] < Constants.rackStopSeconds
        || levels[peak] - levels[cursor] < max(0.005, 3 * sigma)
      {
        continue
      }
      let shift = abs(horizontal[right] - horizontal[peak])
      let rise = levels[right] - levels[peak]
      if rise <= 0 || shift <= max(2 * Constants.dMerge, 1.5 * rise) { continue }
      var path = 0.0
      for pos in peak..<right { path += abs(horizontal[pos + 1] - horizontal[pos]) }
      if shift >= 0.8 * path { return Run(dir: 1, first: con.first, last: peak, beforeRack: true) }
    }
    return nil
  }

  /// beforeRack
  func beforeRack(_ con: Run, _ home: Double) -> Run {
    let end = con.last
    let span = levels[end] - levels[con.first]
    if !(span > 0 && levels[end] > home) { return con }
    var stop = end
    var first = end
    while stop + 1 < times.count && times[stop + 1] - times[end] <= 0.30 { stop += 1 }
    let drop = levels[end] - levels[stop]
    while first > con.first && times[end] - times[first - 1] <= 0.75 { first -= 1 }
    if gaps.missingBetween(times[first], times[stop]) { return con }
    for idx in stride(from: first + 1, to: end, by: 1) {
      if levels[idx] < home - Constants.dMerge || times[end] - times[idx] < 0.15
        || velocity[idx] > vOff
        || velocity[idx - 1] <= vOff
      {
        continue
      }
      var cursor = idx
      while cursor < end && times[cursor + 1] - times[idx] <= 0.15 && velocity[cursor + 1] <= vOff {
        cursor += 1
      }
      if times[cursor] - times[idx] < Constants.rackStopSeconds { continue }
      let peak = argExtreme(levels, idx - 1, cursor, true)
      if isRackShift(peak, stop, span, levels[end] - levels[peak], drop) {
        return Run(dir: 1, first: con.first, last: peak, beforeRack: true)
      }
    }
    return con
  }
}

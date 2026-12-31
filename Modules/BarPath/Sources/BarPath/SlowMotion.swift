import Foundation

/// positionTrend
func positionTrend(_ times: [Double], _ y: [Double], _ first: Int, _ last: Int, _ sigma: Double)
  -> (slope: Double, uncertainty: Double)?
{
  let dir = first <= last ? 1 : -1
  let count = Double(abs(last - first) + 1)
  var sumX = 0.0
  var sumY = 0.0
  var sumXX = 0.0
  var sumXY = 0.0
  for index in stride(from: first, through: last, by: dir) {
    let x = times[index] - times[first]
    let point = y[index] - y[first]
    sumX += x
    sumY += point
    sumXX += x * x
    sumXY += x * point
  }
  let squares = sumXX - sumX * sumX / count
  if squares <= 0 { return nil }
  return ((sumXY - sumX * sumY / count) / squares, sigma / sqrt(squares))
}

extension Signal {
  /// motionFloor
  func motionFloor() -> Double { max(0.00075, 4 * sigma) }

  /// movingBeforeTurn
  func movingBeforeTurn(
    _ pos: Int, _ sign: Int, _ turn: Double, _ direction: Double = 1, _ last: Int = .max
  ) -> Bool {
    let left = blocks.left[pos]
    let right = blocks.right[pos]
    let dir = Double(sign)
    var edge = pos
    while edge > left && edge < right && dir * (times[edge] - turn) > Constants.clockEpsilon {
      edge -= sign
    }
    var back = 0.0
    var largest = 0.0
    var cursor = edge - sign
    while cursor >= left && cursor <= right && cursor <= last {
      let interval = dir * (times[edge] - times[cursor])
      if interval > Constants.windowSeconds + Constants.clockEpsilon { break }
      let step = direction * dir * (raw[cursor + sign] - raw[cursor])
      let rise = direction * dir * (raw[edge] - raw[cursor])
      back += max(0, -step)
      largest = max(largest, step)
      if abs(cursor - edge) >= 3 && interval >= 0.06 - Constants.clockEpsilon
        && rise > motionFloor()
        && back * 4 < rise && largest < 0.8 * rise
      {
        return true
      }
      cursor -= sign
    }
    return false
  }

  /// slowLead: select the interval preceding the fast motion.
  private func leadSamples(_ pos: Int, _ sign: Int) -> Lead? {
    let left = blocks.left[pos]
    let right = blocks.right[pos]
    let dir = Double(sign)
    var first = pos
    var last = pos - sign
    while first > left && first < right
      && dir * (times[pos] - times[first - sign]) < 0.55 - Constants.clockEpsilon
      && velocity[first - sign] > -Constants.stillSpeed
      && velocity[first - sign] < Constants.minSpeedOn
    { first -= sign }
    if first == pos { return nil }
    while last != first && dir * (times[pos] - times[last]) < 0.03 - Constants.clockEpsilon {
      last -= sign
    }
    if sign * (last - first) < 6
      || dir * (times[last] - times[first]) < 0.20 - Constants.clockEpsilon
    {
      return nil
    }
    let indices = stride(from: first, through: last, by: sign)
    let axis = indices.map { dir * (times[$0] - times[pos]) }
    let positions = indices.map { dir * (raw[$0] - raw[pos]) }
    return Lead(pos: pos, sign: sign, first: first, axis: axis, positions: positions)
  }
  /// slowLead
  func slowLead(_ pos: Int, _ sign: Int, _ main: Turn) -> Turn? {
    guard let lead = leadSamples(pos, sign) else { return nil }
    let axis = lead.axis
    let positions = lead.positions
    let dir = Double(sign)
    let count = axis.count
    guard let fit = fitShoulder(axis, positions, .lead), fit.idle >= 3,
      -fit.turn >= 0.16, fit.turn - axis[0] >= 0.06 - Constants.clockEpsilon
    else { return nil }
    let duration = axis[count - 1] - fit.turn
    let height = raw[pos] + dir * fit.height
    if 2 * fit.gain * duration > 0.5 * Constants.minSpeedOn
      || duration < 0.12 - Constants.clockEpsilon
    {
      return nil
    }
    let gain = fit.gain * duration * duration
    let noise = max(sigma, sqrt(fit.loss / Double(count - 3)))
    if noise > 0.00045 || gain < max(0.001, 4 * noise) { return nil }
    guard leadContrast(fit, positions, noise) else { return nil }

    if rejectsLead(lead, fit, main, noise) { return nil }
    if fit.height + fit.gain * fit.turn * fit.turn > max(0.00065, 3 * noise, 0.3 * gain) {
      return nil
    }
    let spread = axis[fit.idle - 1] - axis[0]
    guard let trend = positionTrend(axis, positions, 0, fit.idle - 1, noise),
      abs(trend.slope) <= max(0.0005 / spread, 3 * trend.uncertainty)
    else { return nil }
    let turn = times[pos] + dir * fit.turn
    if movingBeforeTurn(pos, sign, turn) { return nil }
    return Turn(time: turn, y: height, mode: "asymmetric")
  }

  /// slowLead: compare motion and idle means.
  private func leadContrast(_ fit: Shoulder, _ positions: [Double], _ noise: Double) -> Bool {
    let count = positions.count
    var idleMean = 0.0
    var motionMean = 0.0
    for index in 0..<fit.idle { idleMean += positions[index] / Double(fit.idle) }
    for index in fit.idle..<(count - 1) {
      motionMean += positions[index] / Double(count - 1 - fit.idle)
    }
    let uncertainty = noise * sqrt(1 / Double(fit.idle) + 1 / Double(count - 1 - fit.idle))
    if motionMean - idleMean < max(0.00025, 2.5 * uncertainty)
      || positions[count - 1] - idleMean < max(0.001, 3 * noise)
    {
      return false
    }
    return true
  }
  private struct Lead {
    let pos, sign, first: Int
    let axis, positions: [Double]
  }
  /// slowLead: test for a sustained rise before the main turn.
  private func rejectsLead(_ lead: Lead, _ fit: Shoulder, _ main: Turn, _ noise: Double) -> Bool {
    let axis = lead.axis
    let positions = lead.positions
    let count = axis.count
    let first = lead.first
    let sign = lead.sign
    let pos = lead.pos
    let dir = Double(sign)
    let duration = axis[count - 1] - fit.turn
    let height = raw[pos] + dir * fit.height
    let fast = dir * (main.time - times[pos])
    if main.mode == "asymmetric" && (sign > 0 ? main.leftCurve : main.rightCurve) == 0
      && fast - fit.turn > Constants.windowSeconds + Constants.clockEpsilon
      && abs(main.y - height) < 0.00125
    {
      var idle = 0
      var stop = count - 1
      while idle < count && axis[idle] < fit.turn - Constants.clockEpsilon { idle += 1 }
      while stop > idle && axis[stop] > fast + Constants.clockEpsilon { stop -= 1 }
      var mid = stop
      while mid > idle && axis[stop] - axis[mid] < 0.06 - Constants.clockEpsilon { mid -= 1 }
      var begin = mid
      while begin > idle && axis[mid] - axis[begin] < 0.06 - Constants.clockEpsilon { begin -= 1 }
      let early = positionTrend(axis, positions, begin, mid, noise)
      let late = positionTrend(axis, positions, mid, stop, noise)
      let sustained =
        (late?.slope ?? -.infinity) + 1e-9
        >= max(early?.slope ?? .infinity, fit.gain * duration)
      if !sustained {
        let lastIdle = first + sign * (idle - 1)
        let level = raw[pos] + dir * positions[stop]
        let rising = movingBeforeTurn(pos, sign, main.time)
        return priorPlateau(lastIdle, sign, height, level, rising)
      }
    }
    return false
  }
  /// slowLead: inspect the quiet interval before a possible reversal.
  private func priorPlateau(
    _ lastIdle: Int, _ sign: Int, _ height: Double, _ level: Double, _ rising: Bool
  ) -> Bool {
    let left = blocks.left[lastIdle]
    let right = blocks.right[lastIdle]
    let dir = Double(sign)
    var from: Int?
    var opposite = false
    var valley = Double.infinity
    var window = lastIdle
    while window >= left && window <= right {
      defer { window -= sign }
      if dir * (times[lastIdle] - times[window]) > 0.40 + Constants.clockEpsilon
        || abs(velocity[window]) > Constants.stillSpeed
        || abs(raw[window] - height) > 0.002
      {
        break
      }
      valley = min(valley, max(dir * raw[window], dir * raw[window + sign]))
      if abs(raw[window] - level) > 0.0006 {
        from = nil
        opposite = false
        continue
      }
      if from != nil && dir * (raw[window] + raw[window + sign]) * 0.5 - valley > motionFloor()
        && min(dir * raw[window], dir * raw[window + sign]) - valley > 0.0006
      {
        opposite = true
      }
      if from == nil { from = window }
      if let from, dir * (times[from] - times[window]) >= 0.06 - Constants.clockEpsilon,
        abs(window - from) >= 2,
        !rising || opposite
      {
        return true
      }
    }
    return false
  }
  /// slowReversal
  func slowReversal(_ pos: Int, _ sign: Int) -> Turn? {
    let left = blocks.left[pos]
    let right = blocks.right[pos]
    let dir = Double(sign)
    var last = pos - sign
    var first = last
    while first > left && first < right {
      let prev = first - sign
      let interval = dir * (times[first] - times[prev])
      let shiftY = dir * (raw[first] - raw[prev])
      if shiftY <= 0 { break }
      if dir * (times[pos] - times[prev]) > 0.40 + Constants.clockEpsilon { return nil }
      if shiftY > 0.5 * Constants.minSpeedOn * interval {
        if first != last || dir * (times[pos] - times[prev]) > 0.05 + Constants.clockEpsilon {
          return nil
        }
        last = prev
      }
      first = prev
    }
    if abs(last - first) < 4
      || dir * (times[last] - times[first]) < Constants.halfWindow - Constants.clockEpsilon
    {
      return nil
    }
    var check = last
    while check != first && dir * (times[pos] - times[check]) < 0.06 - Constants.clockEpsilon {
      check -= sign
    }
    if dir * (raw[check] - raw[first]) < max(0.001, 6 * sigma) { return nil }
    if dir * (raw[pos] - raw[last]) <= 0
      || dir * (times[pos] - times[last]) > 0.05 + Constants.clockEpsilon
    {
      return nil
    }
    return reversalStart(first, sign)
  }
  /// slowReversal: check the descending side.
  private func reversalStart(_ first: Int, _ sign: Int) -> Turn? {
    let left = blocks.left[first]
    let right = blocks.right[first]
    let dir = Double(sign)
    var before = first
    var descending = true
    var spread = 0.0
    while before > left && before < right
      && (abs(before - first) < 3
        || dir * (times[first] - times[before]) < 0.06 - Constants.clockEpsilon)
    {
      if dir * (raw[before - sign] - raw[before]) <= 0 { descending = false }
      before -= sign
      spread = max(spread, abs(raw[before] - raw[first]))
    }
    if abs(before - first) < 3
      || dir * (times[first] - times[before]) < 0.06 - Constants.clockEpsilon || !descending
      || spread < 0.001
    {
      return nil
    }
    return Turn(time: times[first], y: raw[first], mode: "asymmetric")
  }
}

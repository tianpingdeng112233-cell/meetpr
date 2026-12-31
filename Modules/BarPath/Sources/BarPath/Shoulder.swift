import Foundation

enum ShoulderKind { case ordinary, lead, smooth }
struct Shoulder {
  var turn, loss: Double
  var idle: Int
  var height = 0.0, gain = 0.0, bend = 0.0

  /// shoulderDisplacement
  func shoulderDisplacement(_ x: Double) -> Double {
    let offset = bend * x
    return gain * x * x * x * (1 - 1.5 * offset + 0.6 * offset * offset)
  }
}

/// fitShoulder
func fitShoulder(_ times: [Double], _ positions: [Double], _ kind: ShoulderKind) -> Shoulder? {
  let count = Double(times.count)
  let sum = positions.reduce(0, +)
  let squares = positions.reduce(0) { $0 + $1 * $1 }
  var best: Shoulder?
  /// fitShoulder.fit
  func fit(_ turn: Double) {
    let span = times[times.count - 1] - turn
    if span <= 0 { return }
    var moments = ShoulderMoments(turn: turn, span: span, count: count, sum: sum, squares: squares)
    moments.accumulate(times, positions, kind == .smooth)
    if moments.idle < 2 || times.count - moments.idle < 4 { return }
    if kind == .smooth { moments.solveSmooth(&best) } else { moments.solveOrdinary(kind, &best) }
  }
  for cursor in (kind == .lead ? -40 : -23)...5 { fit(Double(cursor) * 0.01) }
  guard let center = best?.turn else { return nil }
  for cursor in -8...8 { fit(center + Double(cursor) * 0.01 / 8) }
  return best
}

private struct ShoulderMoments {
  let turn, span, count, sum, squares: Double
  var idle = 0
  var baseSum = 0.0
  var nextSum = 0.0
  var lastSum = 0.0
  var firstY = 0.0
  var midY = 0.0
  var lastY = 0.0
  var power0 = 0.0
  var power1 = 0.0
  var power2 = 0.0
  var power3 = 0.0
  var power4 = 0.0
  /// fitShoulder.fit: collect polynomial moments in sample order.
  mutating func accumulate(_ times: [Double], _ positions: [Double], _ smooth: Bool) {
    for index in times.indices {
      let x = (times[index] - turn) / span
      if times[index] <= turn + Constants.clockEpsilon {
        idle += 1
        continue
      }
      let unit = smooth ? x * x * x : x * x
      let value = unit * x
      let window = value * x
      let y = positions[index]
      baseSum += unit
      nextSum += value
      lastSum += window
      firstY += unit * y
      midY += value * y
      lastY += window * y
      power0 += unit * unit
      power1 += unit * value
      power2 += value * value
      power3 += value * window
      power4 += window * window
    }
  }
  /// fitShoulder.fit, lead and ordinary
  func solveOrdinary(_ kind: ShoulderKind, _ best: inout Shoulder?) {
    if kind == .lead {
      let gain = (firstY - baseSum * sum / count) / (power0 - baseSum * baseSum / count)
      guard gain > 0 else { return }
      let level = (sum - gain * baseSum) / count
      let loss = max(0, squares - level * sum - gain * firstY)
      if loss < (best?.loss ?? .infinity) {
        best = Shoulder(
          turn: turn, loss: loss, idle: idle, height: level, gain: gain / (span * span))
      }
      return
    }
    for cubic in [false, true] {
      let combined = cubic ? nextSum : lastSum
      let sumY = cubic ? midY : lastY
      let sumUU = power0 - baseSum * baseSum / count
      let sumUV = (cubic ? power1 : power2) - baseSum * combined / count
      let sumVV = (cubic ? power2 : power4) - combined * combined / count
      let size = firstY - baseSum * sum / count
      let projected = sumY - combined * sum / count
      let det = sumUU * sumVV - sumUV * sumUV
      if det <= 0 { continue }
      var coefficient = (size * sumVV - projected * sumUV) / det
      var delta = (projected * sumUU - size * sumUV) / det
      if delta > 0 {
        delta = 0
        coefficient = size / sumUU
      }
      if !(coefficient > 0 && coefficient + delta > 0) { continue }
      let height = (sum - coefficient * baseSum - delta * combined) / count
      let loss = max(0, squares - height * sum - coefficient * firstY - delta * sumY)
      if loss < (best?.loss ?? .infinity) { best = Shoulder(turn: turn, loss: loss, idle: idle) }
    }
  }
  /// fitShoulder.fit, smooth
  func solveSmooth(_ best: inout Shoulder?) {
    var local = Double.infinity
    var bestZ: Double?
    /// solve
    func solve(_ offset: Double) {
      let error = -1.5 * offset
      let factor = 0.6 * offset * offset
      let combined = baseSum + error * nextSum + factor * lastSum
      let sumY = firstY + error * midY + factor * lastY
      let energy =
        power0 + 2 * error * power1 + (2 * factor + error * error) * power2 + 2 * error * factor
        * power3 + factor * factor * power4
      let gain = (sumY - sum * combined / count) / (energy - combined * combined / count)
      guard gain > 0 else { return }
      let height = (sum - gain * combined) / count
      let loss = max(0, squares - height * sum - gain * sumY)
      if loss < local {
        local = loss
        bestZ = offset
      }
      if loss < (best?.loss ?? .infinity) {
        best = Shoulder(
          turn: turn, loss: loss, idle: idle, height: height, gain: gain / (span * span * span),
          bend: offset / span)
      }
    }
    for cursor in 0...12 { solve(0.7 * Double(cursor) / 12) }
    for scale in [12.0, 96, 768] {
      guard let center = bestZ else { break }
      for cursor in -7...7 {
        let offset = center + 0.7 * Double(cursor) / (scale * 8)
        if offset >= 0 && offset <= 0.7 { solve(offset) }
      }
    }
  }
}

typealias EarlyFit = (count: Int, loss: Double)
/// supportsShoulder
func supportsShoulder(
  _ times: [Double], _ positions: [Double], _ quad: Shoulder, _ ramp: Shoulder,
  _ early: EarlyFit?
) -> Bool {
  let count = Double(times.count)
  if ramp.idle < 3 || ramp.loss > (count - 4) * 1e-6 { return false }
  var residual = ramp.loss
  var reference = quad.loss
  var freedom = count - 4
  var ratio = 0.5
  if let early {
    var check = 0.0
    for index in 0..<early.count {
      let error =
        positions[index] - ramp.height - ramp.shoulderDisplacement(max(0, times[index] - ramp.turn))
      check += error * error
    }
    if check >= early.loss { return false }
    let common = min(ramp.idle, quad.idle)
    var sum = 0.0
    var energy = 0.0
    for index in 0..<common {
      sum += positions[index]
      energy += positions[index] * positions[index]
    }
    let floor = max(0, energy - sum * sum / Double(common))
    residual = max(0, residual - floor)
    reference -= floor
    freedom = count - Double(common) - 2
    ratio = 0.7
  }
  return residual < ratio * reference && (residual == 0 || freedom * log(reference / residual) >= 9)
}

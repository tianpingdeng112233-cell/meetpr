import Foundation

struct Run {
  var dir: Int
  var first, last: Int
  var beforeRack = false
}

struct Turn {
  var time, y: Double
  var mode = "raw"
  var startTime, endTime: Double?
  var loss = 0.0
  var leftCurve, rightCurve: Double?

  /// turnBoundaryTime
  func turnBoundaryTime(_ phaseStart: Bool) -> Double {
    (phaseStart ? endTime : startTime) ?? time
  }
}

/// argExtreme
func argExtreme(_ levels: [Double], _ loIndex: Int, _ hiIndex: Int, _ wantMax: Bool) -> Int {
  var best = loIndex
  if hiIndex > loIndex {
    for index in (loIndex + 1)...hiIndex
    where wantMax ? levels[index] > levels[best] : levels[index] < levels[best] { best = index }
  }
  return best
}

struct Signal {
  let times, levels, velocity, horizontal, raw, quality: [Double]
  let blocks: Blocks
  let gaps: Gaps
  let sigma, vOn, vOff: Double
  let incompleteRaw: Bool
}

extension Signal {
  /// nearestTimeIndex
  func nearestTimeIndex(_ index: Int, _ time: Double) -> Int {
    var index = index
    while index > 0 && abs(times[index - 1] - time) < abs(times[index] - time) { index -= 1 }
    while index + 1 < times.count && abs(times[index + 1] - time) < abs(times[index] - time) {
      index += 1
    }
    return index
  }

  /// snapIndex / refineExtremum: contiguous observations within the time radius.
  private func timeWindow(_ index: Int, _ span: Double, _ left: Int, _ right: Int) -> (Int, Int) {
    var loIndex = index
    var hiIndex = index
    while loIndex > left && times[index] - times[loIndex - 1] <= span + Constants.clockEpsilon {
      loIndex -= 1
    }
    while hiIndex < right && times[hiIndex + 1] - times[index] <= span + Constants.clockEpsilon {
      hiIndex += 1
    }
    return (loIndex, hiIndex)
  }

  /// snapIndex
  func snapIndex(_ index: Int, _ wantMax: Bool, _ tol: Double) -> Int {
    let (loIndex, hiIndex) = timeWindow(index, Constants.snapWindowSeconds, 0, times.count - 1)
    let best = levels[argExtreme(levels, loIndex, hiIndex, wantMax)]
    var pick = index
    var dist = Int.max
    for cursor in loIndex...hiIndex {
      if wantMax ? levels[cursor] < best - tol : levels[cursor] > best + tol { continue }
      if abs(cursor - index) < dist {
        dist = abs(cursor - index)
        pick = cursor
      }
    }
    return pick
  }

  /// refineExtremum
  func refineExtremum(_ y: [Double], _ index: Int, _ wantMax: Bool, _ span: Double, _ bounded: Bool)
    -> Turn
  {
    let left = bounded ? blocks.left[index] : 0
    let right = bounded ? blocks.right[index] : times.count - 1
    let (loIndex, hiIndex) = timeWindow(index, span, left, right)
    let fallback = Turn(time: times[index], y: y[index])
    guard hiIndex - loIndex >= 3 && span > 0 else { return fallback }
    var sum0 = 0.0
    var sum1 = 0.0
    var sum2 = 0.0
    var sum3 = 0.0
    var sum4 = 0.0
    var rhs0 = 0.0
    var rhs1 = 0.0
    var rhs2 = 0.0
    for pos in loIndex...hiIndex {
      let x = (times[pos] - times[index]) / span
      let square = x * x
      sum0 += 1
      sum1 += x
      sum2 += square
      sum3 += square * x
      sum4 += square * square
      rhs0 += y[pos]
      rhs1 += x * y[pos]
      rhs2 += square * y[pos]
    }
    guard let inv = invertSquare([sum0, sum1, sum2, sum1, sum2, sum3, sum2, sum3, sum4], 3) else {
      return fallback
    }
    let constant = inv[0] * rhs0 + inv[1] * rhs1 + inv[2] * rhs2
    let linear = inv[3] * rhs0 + inv[4] * rhs1 + inv[5] * rhs2
    let quadratic = inv[6] * rhs0 + inv[7] * rhs1 + inv[8] * rhs2
    var squares = 0.0
    for pos in loIndex...hiIndex {
      let x = (times[pos] - times[index]) / span
      let residual = y[pos] - (constant + linear * x + quadratic * x * x)
      squares += residual * residual
    }
    let noise = sqrt(squares / Double(max(1, hiIndex - loIndex - 2)))
    let vertex = -linear / (2 * quadratic)
    if (wantMax ? quadratic < 0 : quadratic > 0) && abs(vertex) <= 1 && abs(quadratic) >= 3 * noise
    {
      let level = constant + linear * vertex + quadratic * vertex * vertex
      if level.isFinite {
        return Turn(time: times[index] + vertex * span, y: level, mode: "parabola")
      }
    }
    return plateau(y, index, left...right, noise)
  }
  /// refineExtremum: plateau fallback
  private func plateau(_ y: [Double], _ index: Int, _ bounds: ClosedRange<Int>, _ noise: Double)
    -> Turn
  {
    let left = bounds.lowerBound
    let right = bounds.upperBound
    let fallback = Turn(time: times[index], y: y[index])
    let tol = max(4 * noise, 0)
    var loIndex = index
    var hiIndex = index
    while loIndex > left && times[index] - times[loIndex - 1] <= 0.5
      && abs(y[loIndex - 1] - y[index]) <= tol
    { loIndex -= 1 }
    while hiIndex < right && times[hiIndex + 1] - times[index] <= 0.5
      && abs(y[hiIndex + 1] - y[index]) <= tol
    { hiIndex += 1 }
    return hiIndex > loIndex
      ? Turn(
        time: times[index], y: median(Array(y[loIndex...hiIndex])), mode: "plateau",
        startTime: times[loIndex], endTime: times[hiIndex]) : fallback
  }

  /// estimateTurnLevel: allow two brief excursions beyond the quiet threshold.
  private func quietBounds(_ index: Int) -> (Int, Int) {
    var loIndex = index
    var hiIndex = index
    var miss = 0
    while loIndex > blocks.left[index]
      && times[index] - times[loIndex - 1] <= 2 + Constants.clockEpsilon
    {
      miss = abs(velocity[loIndex - 1]) <= vOn ? 0 : miss + 1
      if miss > 2 { break }
      loIndex -= 1
    }
    loIndex += min(miss, 2)
    miss = 0
    while hiIndex < blocks.right[index]
      && times[hiIndex + 1] - times[index] <= 2 + Constants.clockEpsilon
    {
      miss = abs(velocity[hiIndex + 1]) <= vOn ? 0 : miss + 1
      if miss > 2 { break }
      hiIndex += 1
    }
    hiIndex -= min(miss, 2)
    return (loIndex, hiIndex)
  }
  /// estimateTurnLevel
  func estimateTurnLevel(_ index: Int, _ wantMax: Bool) -> Turn {
    let refined = refineExtremum(levels, index, wantMax, 0.12, true)
    guard abs(velocity[index]) <= vOn else { return refined }
    let (loIndex, hiIndex) = quietBounds(index)
    guard hiIndex > loIndex, times[hiIndex] - times[loIndex] >= 0.15 else { return refined }
    let buf = Array(levels[loIndex...hiIndex])
    let level = median(buf)
    if refined.mode == "parabola" {
      let flat = buf.filter { abs($0 - level) <= max(3 * sigma, 0.0005) }
      if Double(flat.count) / Double(buf.count) < 0.65 { return refined }
    }
    let tol = max(1.5 * sigma, 0.0005)
    var first = loIndex
    var last = hiIndex
    while first < hiIndex && abs(levels[first] - level) > tol { first += 1 }
    while last > loIndex && abs(levels[last] - level) > tol { last -= 1 }
    if last < first {
      first = loIndex
      last = hiIndex
    }
    return Turn(
      time: times[index], y: level, mode: "quiet", startTime: times[first], endTime: times[last])
  }

  /// measuredTurn
  func measuredTurn(_ index: Int, _ sign: Int) -> Turn? {
    let span =
      max(
        0.067, times[min(index + 2, times.count - 1)] - times[index],
        times[index] - times[max(index - 2, 0)]) + 1e-6
    if span > Constants.halfWindow
      || gaps.missingBetween(times[index] - 2 * span, times[index] + 2 * span)
    {
      return nil
    }
    var loIndex = index
    var hiIndex = index
    while loIndex > 0 && times[index] - times[loIndex - 1] <= span { loIndex -= 1 }
    while hiIndex + 1 < times.count && times[hiIndex + 1] - times[index] <= span { hiIndex += 1 }
    let cursor = argExtreme(raw, loIndex, hiIndex, sign < 0)
    let alt = refineExtremum(raw, cursor, sign < 0, span, false)
    return alt.mode == "parabola" ? alt : Turn(time: times[cursor], y: raw[cursor])
  }

  /// supportsSplitTurn
  func supportsSplitTurn(_ loIndex: Int, _ hiIndex: Int, _ best: Turn) -> Bool {
    let count = Double(hiIndex - loIndex + 1)
    var sumX = 0.0
    var sumX2 = 0.0
    var sumY = 0.0
    for index in loIndex...hiIndex {
      let x = times[index] - best.time
      sumX += x
      sumX2 += x * x
      sumY += raw[index]
    }
    var sumUU = 0.0
    var sumUV = 0.0
    var sumVV = 0.0
    var sumUZ = 0.0
    var sumVZ = 0.0
    var sumZZ = 0.0
    for index in loIndex...hiIndex {
      let x = times[index] - best.time
      let unit = x - sumX / count
      let value = x * x - sumX2 / count
      let offset = raw[index] - sumY / count
      sumUU += unit * unit
      sumUV += unit * value
      sumVV += value * value
      sumUZ += unit * offset
      sumVZ += value * offset
      sumZZ += offset * offset
    }
    let det = sumUU * sumVV - sumUV * sumUV
    guard det > 0 else { return false }
    let single =
      sumZZ - (sumVV * sumUZ * sumUZ - 2 * sumUV * sumUZ * sumVZ + sumUU * sumVZ * sumVZ) / det
    return single > 4 * max(0, best.loss)
  }
}

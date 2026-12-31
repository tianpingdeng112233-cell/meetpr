import Foundation

extension Signal {
  private struct TurnFit {
    let index, sign: Int
    let flat, extended, longTurn: Bool
    var direction: Double { Double(sign) }
    var support: Double { extended ? 0.62 : longTurn ? 0.40 : flat ? 0.25 : 0.21 }
    var activeSpan: Double { extended ? 0.45 : 0.27 }
  }

  /// fitStationaryTurn: expand the two sides of the support interval.
  private func fitBounds(_ index: Int, _ center: Double, _ spanL: Double, _ spanR: Double) -> (
    Int, Int
  ) {
    var loIndex = index
    while loIndex > 0 && times[loIndex] > center { loIndex -= 1 }
    while loIndex + 1 < times.count && times[loIndex + 1] <= center { loIndex += 1 }
    var hiIndex = loIndex
    while loIndex > 0 && times[loIndex - 1] >= center - spanL - Constants.clockEpsilon {
      loIndex -= 1
    }
    while hiIndex + 1 < times.count && times[hiIndex + 1] <= center + spanR + Constants.clockEpsilon
    {
      hiIndex += 1
    }
    return (loIndex, hiIndex)
  }
  /// fitStationaryTurn
  func fitStationaryTurn(
    _ index: Int, _ sign: Int, _ estimate: Turn, _ slow: Bool, _ flat: Bool,
    _ extended: Bool = false
  ) -> Turn? {
    let left = blocks.left[index]
    let right = blocks.right[index]
    let longTurn = extended || (slow && estimate.mode == "quiet")
    var center = longTurn && !extended ? estimate.turnBoundaryTime(sign > 0) : times[index]
    var loIndex = index
    var hiIndex = index
    var best: Turn?
    let options = TurnFit(
      index: index, sign: sign, flat: flat, extended: extended, longTurn: longTurn)
    let support = options.support
    let activeSpan = options.activeSpan
    /// fitStationaryTurn.fit
    func fit(_ time: Double) {
      if let candidate = stationaryFit(time, loIndex...hiIndex, options),
        candidate.loss < (best?.loss ?? .infinity)
      {
        best = candidate
      }
    }
    for pass in 0...1 {
      var span = longTurn ? (pass == 0 ? 0.4 : 0.27) : (pass == 0 ? 0.20 : 0.135)
      if extended { span = pass == 0 ? 0.5 : activeSpan }
      let rest = extended && pass == 1 ? 0.17 : span
      let spanL = sign > 0 ? rest : span
      let spanR = sign > 0 ? span : rest
      (loIndex, hiIndex) = fitBounds(index, center, spanL, spanR)
      if flat {
        loIndex = max(loIndex, left + 1)
        hiIndex = min(hiIndex, right - 1)
      }
      if hiIndex - loIndex < (flat ? 5 : 6) { return nil }
      if !flat && gaps.missingBetween(center - support, center + support) { return nil }
      best = nil
      let range = longTurn ? (pass == 0 ? 0.30 : 0.09) : (pass == 0 ? 0.12 : 0.045)
      for size in -12...12 { fit(center + Double(size) * range / 12) }
      guard let best else { return nil }
      center = best.time
    }
    for size in -8...8 { fit(center + Double(size) * 0.0005) }
    guard let best else { return nil }
    return validateFit(best, loIndex...hiIndex, options)
  }

  /// fitStationaryTurn.fit: solve the two curvatures sharing one vertex.
  private func stationaryFit(_ turn: Double, _ range: ClosedRange<Int>, _ options: TurnFit) -> Turn?
  {
    let index = options.index
    let sign = options.sign
    let flat = options.flat
    let direction = options.direction
    var (left2, left4, leftY) = (0.0, 0.0, 0.0)
    var (right2, right4, rightY) = (0.0, 0.0, 0.0)
    var (offset, sumZZ) = (0.0, 0.0)
    let count = Double(range.count)
    for cursor in range {
      let delta = (raw[cursor] - raw[index]) * direction
      let x = times[cursor] - turn
      let sum = x * x
      if x < 0 {
        left2 += sum
        left4 += sum * sum
        leftY += sum * delta
      } else {
        right2 += sum
        right4 += sum * sum
        rightY += sum * delta
      }
      offset += delta
      sumZZ += delta * delta
    }
    guard left4 > 0, right4 > 0 else { return nil }
    var (height, leftBend, rightBend) = (0.0, 0.0, 0.0)
    if !flat {
      let den = count - left2 * left2 / left4 - right2 * right2 / right4
      if den <= 1e-9 { return nil }
      height = (offset - left2 * leftY / left4 - right2 * rightY / right4) / den
      leftBend = (leftY - height * left2) / left4
      rightBend = (rightY - height * right2) / right4
      if leftBend < 0 && rightBend < 0 { return nil }
    }
    if flat ? sign > 0 : leftBend < 0 {
      height = (offset - right2 * rightY / right4) / (count - right2 * right2 / right4)
      leftBend = 0
      rightBend = (rightY - height * right2) / right4
    } else if flat || rightBend < 0 {
      height = (offset - left2 * leftY / left4) / (count - left2 * left2 / left4)
      leftBend = (leftY - height * left2) / left4
      rightBend = 0
    }
    guard leftBend >= 0, rightBend >= 0 else { return nil }
    let loss = sumZZ - (height * offset + leftBend * leftY + rightBend * rightY)
    return Turn(
      time: turn, y: raw[index] + height * direction, mode: "asymmetric", loss: loss,
      leftCurve: leftBend, rightCurve: rightBend)
  }

  /// fitStationaryTurn: reject implausible or unsupported fits.
  private func validateFit(_ best: Turn, _ range: ClosedRange<Int>, _ options: TurnFit) -> Turn? {
    let loIndex = range.lowerBound
    let hiIndex = range.upperBound
    let sign = options.sign
    let flat = options.flat
    let extended = options.extended
    let left = blocks.left[options.index]
    let right = blocks.right[options.index]
    let longTurn = options.longTurn
    let support = options.support
    let activeSpan = options.activeSpan
    guard let leftBend = best.leftCurve, let rightBend = best.rightCurve else {
      return nil
    }
    let free = leftBend > 0 && rightBend > 0 ? 4 : 3
    let rms = sqrt(max(0, best.loss) / Double(max(1, hiIndex - loIndex + 1 - free)))
    if best.time < times[loIndex + (flat && sign > 0 ? 1 : 2)]
      || best.time > times[hiIndex - (flat && sign < 0 ? 1 : 2)]
    {
      return nil
    }
    if flat {
      let idle = sign > 0 ? best.time - times[left] : times[right] - best.time
      let movement = sign > 0 ? times[hiIndex] - best.time : best.time - times[loIndex]
      if idle < 0.06 || movement < (extended ? 0.40 : 0.10) { return nil }
    } else if gaps.missingBetween(best.time - support, best.time + support) {
      return nil
    }
    let active = sign > 0 ? rightBend : leftBend
    let maxErr = max(0.00125, 2 * sigma)
    let measurable =
      longTurn
      ? active * activeSpan * activeSpan >= 0.004
      : active * 0.10 >= (flat ? 0.05 : Constants.minSpeedOn)
    if !measurable || rms > maxErr || 2 * max(leftBend, rightBend) > Constants.accelLimit {
      return nil
    }
    if min(leftBend, rightBend) > 0.4 * max(leftBend, rightBend)
      && !supportsSplitTurn(loIndex, hiIndex, best)
    {
      return nil
    }
    return validateResiduals(best, range, options, rms, maxErr)
  }
  /// fitStationaryTurn: validate the stationary side and both held-out intervals.
  private func validateResiduals(
    _ best: Turn, _ range: ClosedRange<Int>, _ options: TurnFit, _ rms: Double, _ maxErr: Double
  ) -> Turn? {
    let loIndex = range.lowerBound
    let hiIndex = range.upperBound
    let sign = options.sign
    let flat = options.flat
    let extended = options.extended
    let direction = options.direction
    let longTurn = options.longTurn
    let left = blocks.left[options.index]
    let right = blocks.right[options.index]
    guard let leftBend = best.leftCurve, let rightBend = best.rightCurve else { return nil }
    if flat {
      var residual = 0.0
      var count = 0.0
      for window in loIndex...hiIndex where (times[window] - best.time) * direction <= 0 {
        let error = raw[window] - best.y
        residual += error * error
        count += 1
      }
      if rms > 0.001 || count < 2 || residual > count * 0.001 * 0.001 { return nil }
    }
    for side in [-1, 1] {
      let coefficient = side < 0 ? leftBend : rightBend
      var count = 0.0
      var squares = 0.0
      var scale = 0.0
      let validationSpan = extended ? (side == sign ? 0.60 : 0.26) : longTurn ? 0.39 : 0
      var cursor = side < 0 ? loIndex - 1 : hiIndex + 1
      while left <= cursor && cursor <= right {
        let interval = times[cursor] - best.time
        if abs(interval)
          > (validationSpan > 0 ? validationSpan : (flat && count == 0 ? 0.25 : 0.21))
          + Constants.clockEpsilon
        {
          break
        }
        let pred = coefficient * interval * interval
        let error = (raw[cursor] - best.y) * direction - pred
        squares += error * error
        scale += pred * pred
        count += 1
        cursor += side
      }
      if count < 1 || squares > count * 4 * maxErr * maxErr + 0.04 * scale { return nil }
    }
    return best
  }

  /// supportedTurn
  func supportedTurn(_ index: Int, _ sign: Int, _ estimate: Turn, _ slow: Bool) -> Turn {
    if slow {
      var cursor = index
      let threshold = 0.25 * Constants.minSpeedOn
      let quiet = velocity[index] < threshold
      let dir = quiet ? sign : -sign
      while cursor > blocks.left[index] && cursor < blocks.right[index]
        && abs(times[cursor] - times[index]) < 2
        && (velocity[cursor] < threshold) == quiet
      { cursor += dir }
      if let extended = fitStationaryTurn(cursor, sign, estimate, slow, true, true) {
        return extended
      }
    }
    return fitStationaryTurn(index, sign, estimate, slow, true) ?? fitStationaryTurn(
      index, sign, estimate, slow, false) ?? estimate
  }
}

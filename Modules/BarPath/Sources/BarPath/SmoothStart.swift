import Foundation

extension Signal {
  /// smoothStart
  func smoothStart(_ index: Int, _ sign: Int, _ main: Turn, _ duration: Double) -> Turn {
    if duration < Constants.windowSeconds + 0.05 { return main }
    let left = blocks.left[index]
    let right = blocks.right[index]
    let dir = Double(sign)
    let radius = Constants.windowSeconds - 0.02
    var pos = index
    var main = main
    while pos > left && pos < right && velocity[pos] < Constants.minSpeedOn
      && abs(times[pos] - times[index]) < radius - Constants.clockEpsilon
    { pos += sign }
    while pos > left && pos < right && velocity[pos - sign] >= Constants.minSpeedOn
      && abs(times[pos] - times[index]) < radius - Constants.clockEpsilon
    { pos -= sign }
    if pos <= left || pos >= right || velocity[pos] < Constants.minSpeedOn { return main }
    if let lead = slowLead(pos, sign, main) ?? slowReversal(pos, sign),
      abs(lead.y - main.y) <= 0.003
    {
      return lead
    }
    if main.mode == "parabola", dir * (times[pos] - main.time) > Constants.halfWindow,
      let retry = fitStationaryTurn(pos, sign, main, false, true),
      dir * (retry.time - main.time) > 0,
      abs(retry.y - main.y) < 0.003, !movingBeforeTurn(pos, sign, retry.time)
    {
      main = retry
    }
    var before = pos
    while before > left && before < right
      && abs(times[before - sign] - times[pos]) <= radius + Constants.clockEpsilon
      && velocity[before - sign] <= Constants.minSpeedOn
      && velocity[before - sign] >= -Constants.stillSpeed
    { before -= sign }
    if abs(pos - before) < 3 { return main }
    let boundary = main.turnBoundaryTime(sign > 0)
    var early: EarlyFit?
    let narrow = min(0.20, 0.135 * max(1, duration))
    let wide = min(0.40, 0.5 * duration - abs(times[pos] - boundary))
    let anchor = RampAnchor(pos: pos, sign: sign, before: before, boundary: boundary)
    if let result = evaluate(anchor, narrow, false, &early) { return result }
    if early != nil && wide > narrow, let result = evaluate(anchor, wide, true, &early) {
      return result
    }
    return main
  }

  private struct RampAnchor {
    let pos, sign, before: Int
    let boundary: Double
  }
  /// smoothStart.evaluate
  private func evaluate(
    _ anchor: RampAnchor, _ span: Double, _ extended: Bool, _ early: inout EarlyFit?
  ) -> Turn? {
    let pos = anchor.pos
    let sign = anchor.sign
    let before = anchor.before
    let left = blocks.left[pos]
    let right = blocks.right[pos]
    let dir = Double(sign)
    var last = pos
    while last > left && last < right
      && dir * (times[last + sign] - times[pos]) <= span + Constants.clockEpsilon
      && velocity[last + sign] > 0
    { last += sign }
    if last <= left || last >= right || abs(last - pos) < 3 { return nil }
    let after = last + sign
    if dir * (times[after] - times[last]) > 0.05 + Constants.clockEpsilon || velocity[after] < 0 {
      return nil
    }
    let indices = stride(from: before + sign, to: after, by: sign)
    let axis = indices.map { dir * (times[$0] - times[pos]) }
    let positions = indices.map { dir * (raw[$0] - raw[pos]) }
    guard let quad = fitShoulder(axis, positions, .ordinary) else { return nil }
    if !extended { early = (axis.count, quad.loss) }
    if extended && axis.count == early?.count { return nil }
    guard let ramp = fitShoulder(axis, positions, .smooth),
      supportsShoulder(axis, positions, quad, ramp, extended ? early : nil)
    else { return nil }
    return validateRamp(anchor, last, ramp, positions)
  }
  /// smoothStart.evaluate: validate extrapolation and motion.
  private func validateRamp(
    _ anchor: RampAnchor, _ last: Int, _ ramp: Shoulder, _ positions: [Double]
  ) -> Turn? {
    let pos = anchor.pos
    let sign = anchor.sign
    let before = anchor.before
    let boundary = anchor.boundary
    let after = last + sign
    let dir = Double(sign)
    let turn = times[pos] + dir * ramp.turn
    let extend = dir * (boundary - turn)
    if !(extend > 0 && extend <= Constants.halfWindow) { return nil }
    if dir * (turn - times[before]) < 0.065 - Constants.clockEpsilon
      || dir * (times[last] - turn) < 0.10 - Constants.clockEpsilon
    {
      return nil
    }
    var idleSS = 0.0
    for cursor in 0..<ramp.idle {
      let error = positions[cursor] - ramp.height
      idleSS += error * error
    }
    if idleSS > Double(ramp.idle) * 1e-6 || movingBeforeTurn(pos, sign, turn) { return nil }
    let gain = ramp.gain
    let bend = ramp.bend
    let interval = dir * (times[after] - turn)
    let offset = bend * interval
    let peak = bend > 0 ? min((3 - sqrt(3.0)) / (6 * bend), interval) : interval
    let accel = 6 * gain * peak * (1 - bend * peak) * (1 - 2 * bend * peak)
    if offset > 0.8
      || 3 * gain * interval * interval * (1 - offset) * (1 - offset) < Constants.minSpeedOn
      || accel > Constants.accelLimit
    {
      return nil
    }
    let height = raw[pos] + dir * ramp.height
    let disp = ramp.shoulderDisplacement(interval)
    let noise = 2 * max(0.00125, 2 * sigma)
    if disp < 0.005 || abs(raw[before] - height) > noise
      || abs(dir * (raw[after] - height) - disp) > v8Hypot(noise, 0.2 * disp)
    {
      return nil
    }
    return Turn(time: turn, y: height, mode: "asymmetric")
  }
  /// continuousTurn
  func continuousTurn(_ loIndex: Int, _ hiIndex: Int) -> Bool {
    let tol = max(0.0006, 3 * sigma)
    for cursor in loIndex..<hiIndex {
      if times[cursor + 1] - times[cursor] > 0.10 + Constants.clockEpsilon { return false }
      var low = raw[cursor]
      var high = raw[cursor]
      for pos in (cursor + 1)...hiIndex {
        low = min(low, raw[pos])
        high = max(high, raw[pos])
        if high - low > tol { break }
        let begin = cursor > loIndex ? (times[cursor - 1] + times[cursor]) / 2 : times[cursor]
        let end = pos < hiIndex ? (times[pos] + times[pos + 1]) / 2 : times[pos]
        if end - begin >= Constants.tMerge - Constants.clockEpsilon { return false }
      }
    }
    return true
  }

  /// pairedBottom: require measurements on both sides.
  private func bottomSupport(_ hiIndex: Int, _ turn: Turn, _ minRise: Double) -> Int? {
    let left = blocks.left[hiIndex]
    let right = blocks.right[hiIndex]
    var pre = hiIndex
    var post = hiIndex
    while pre > left && times[pre] > turn.time - 0.09 { pre -= 1 }
    while post < right && times[post] < turn.time + 0.09 { post += 1 }
    if raw[pre] - turn.y < minRise || raw[post] - turn.y < 0.5 * minRise { return nil }
    return pre
  }
  /// pairedBottom
  func pairedBottom(_ ecc: Run?, _ index: Int, _ main: Turn) -> Turn {
    guard let ecc, ecc.first < index, times[ecc.last] <= times[index] + Constants.snapWindowSeconds
    else { return main }
    let edge = main.turnBoundaryTime(true)
    let left = blocks.left[index]
    let right = blocks.right[index]
    if ecc.last < left || edge - times[ecc.last] > 2 * Constants.tMerge { return main }
    var first = min(ecc.last, index)
    while first > left && times[first - 1] >= times[min(ecc.last, index)] - 0.1 { first -= 1 }
    let hiIndex = argExtreme(levels, first, index, false)
    if hiIndex == first || hiIndex == left || edge - times[hiIndex] < 0.05
      || edge - times[hiIndex] > 2 * Constants.tMerge
    {
      return main
    }
    let minRise = max(0.0015, 4 * sigma)
    guard let turn = measuredTurn(hiIndex, 1), edge - turn.time >= 0.05,
      main.y - turn.y >= max(0.003, minRise), main.y - turn.y <= Constants.dMerge
    else { return main }
    guard let pre = bottomSupport(hiIndex, turn, minRise) else { return main }
    let end = nearestTimeIndex(index, edge)
    if end > right || gaps.missingBetween(times[pre], times[end]) { return main }
    var check = end
    while check > hiIndex && edge - times[check] < 0.06 { check -= 1 }
    if check - hiIndex < 3 || times[check] - times[hiIndex] < 0.09 { return main }
    return confirmedBottom(hiIndex, check, end, turn, edge) ?? main
  }
  /// pairedBottom: verify the rise and subsequent valley.
  private func confirmedBottom(
    _ hiIndex: Int, _ check: Int, _ end: Int, _ turn: Turn, _ edge: Double
  ) -> Turn? {
    let minRise = max(0.0015, 4 * sigma)
    let right = blocks.right[hiIndex]
    var extent = 0.0
    var length = 0.0
    var high = hiIndex
    var last = hiIndex
    for cursor in (hiIndex + 1)...check {
      let rise = raw[cursor] - turn.y
      if rise > Constants.dMerge || rise < -minRise { return nil }
      if cursor == check || abs(raw[cursor] - raw[last]) > 3 * sigma {
        length += abs(raw[cursor] - raw[last])
        last = cursor
      }
      if rise > extent {
        high = cursor
        extent = rise
      }
    }
    if extent < max(0.005, 6 * sigma) || edge - times[high] > Constants.tMerge
      || length > extent * 1.75
      || !continuousTurn(hiIndex, end)
    {
      return nil
    }
    var limit = end
    while limit < right && times[limit + 1] - edge <= 0.067 && raw[limit + 1] <= raw[high]
      && times[limit + 1] - times[limit] <= 0.1
    { limit += 1 }
    let valley = argExtreme(raw, high, limit, false)
    if raw[high] - raw[valley] <= max(0.0006, 5 * sigma) || raw[valley] < turn.y - minRise
      || gaps.missingBetween(times[high], times[valley])
    {
      return nil
    }
    return Turn(time: turn.time, y: turn.y, mode: "asymmetric")
  }
}

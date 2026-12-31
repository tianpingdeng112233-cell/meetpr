import Foundation

public struct ConcentricAdjustment: Codable, Sendable {
  public internal(set) var index: Int?
  public let startSeconds, endSeconds, startCM, endCM: Double
}

struct RepMetrics {
  let phase: Phase
  let observed: Phase
  let device: Phase?
  var eccentric: Phase?
  let start, end, peak: Double
  let order: String
  let adjustment: ConcentricAdjustment?
  let uncertain: Bool
  let tail: Double?
  let gapCount: Int
  let qualityMedian: Double?
  var boundaryLimited = false
  var reviewHome = false
  let dwellDetected: Double
  var homeDwell, pauseDuration: Double?
  var stickV: Double?
}

extension Signal {
  /// computeRepMetrics, geometric turn estimates (PHASE_DELTA_M = 0).
  func concentricTurns(_ ecc: Run?, _ con: Run) -> Phase? {
    var iBot = argExtreme(levels, con.first, con.last, false)
    let decision = firstEquivalentPeak(iBot, argExtreme(levels, con.first, con.last, true))
    var iTop = decision.index
    var bottom = estimateTurnLevel(iBot, false)
    var top = estimateTurnLevel(iTop, true)
    let tol = max(0.001, 3 * sigma)
    if bottom.mode == "quiet" && bottom.turnBoundaryTime(true) < times[iBot]
      && bottom.y - levels[iBot] > tol
    {
      bottom = measuredTurn(iBot, 1) ?? bottom
    }
    if decision.rebound
      || (top.mode == "quiet" && top.turnBoundaryTime(false) > times[iTop]
        && levels[iTop] - top.y > tol)
    {
      top = measuredTurn(iTop, -1) ?? top
    }
    let slow = !stride(from: iBot, through: iTop, by: 1).contains {
      velocity[$0] >= 2.5 * Constants.minSpeedOn
    }
    bottom = supportedTurn(iBot, 1, bottom, slow)
    top = supportedTurn(iTop, -1, top, slow)
    if !slow {
      let duration = times[iTop] - times[iBot]
      bottom = smoothStart(iBot, 1, bottom, duration)
      top = smoothStart(iTop, -1, top, duration)
      bottom = pairedBottom(ecc, iBot, bottom)
      if !con.beforeRack {
        top = continuedFinish(iTop, top, bottom, ecc)
      } else if top.mode == "quiet" && top.turnBoundaryTime(false) > times[iTop] + 0.07 {
        top = measuredTurn(iTop, -1) ?? top
      }
    }
    if bottom.mode == "asymmetric" { iBot = nearestTimeIndex(iBot, bottom.time) }
    if top.mode == "asymmetric" { iTop = nearestTimeIndex(iTop, top.time) }
    guard top.y > bottom.y, iTop > iBot else { return nil }
    bottom.time = bottom.turnBoundaryTime(true)
    top.time = top.turnBoundaryTime(false)
    guard top.time > bottom.time else { return nil }
    return Phase(first: iBot, last: iTop, start: bottom, end: top)
  }

  /// computeRepMetrics, eccentric window
  func eccentricPhase(_ ecc: Run, _ con: Run, _ phase: Phase) -> Phase? {
    let upper = argExtreme(levels, ecc.first, ecc.last, true)
    let lower = argExtreme(levels, ecc.first, ecc.last, false)
    guard lower > upper else { return nil }
    let bottom = estimateTurnLevel(lower, false)
    let top = estimateTurnLevel(upper, true)
    var start = top.turnBoundaryTime(true)
    var end = bottom.turnBoundaryTime(false)
    var high = top.y
    var low = bottom.y
    if Constants.phaseDuration.contains(end - start) {
      let early = eccentricEdge(top, upper, start, 1)
      let late = eccentricEdge(bottom, lower, end, -1)
      if late - early >= Constants.phaseMin {
        start = early
        end = late
      }
      if ecc.first < con.first && end > phase.start.time {
        end = phase.start.time
        low = phase.start.y
      }
      if ecc.first > con.first && start < phase.end.time {
        start = phase.end.time
        high = phase.end.y
      }
      if end - start < Constants.phaseMin { return nil }
    }
    guard end > start, high > low else { return nil }
    return Phase(
      first: upper, last: lower, start: Turn(time: start, y: high), end: Turn(time: end, y: low))
  }

  /// movmean
  func movmean(_ index: Int, bounded: Bool = true) -> Double {
    let loIndex = max(bounded ? blocks.left[index] : 0, index - 1)
    let hiIndex = min(bounded ? blocks.right[index] : velocity.count - 1, index + 1)
    return velocity[loIndex...hiIndex].reduce(0, +) / Double(hiIndex - loIndex + 1)
  }

  /// computeRepMetrics.concentricPeak
  private func concentricPeak(_ con: Run, _ phase: Phase) -> Double {
    var peak = -Double.infinity
    for index in con.first...con.last
    where times[index] >= phase.start.time - 1e-9 && times[index] <= phase.end.time + 1e-9 {
      peak = max(peak, movmean(index))
    }
    return peak
  }
  /// computeRepMetrics: include observed samples on both sides of each phase.
  private func repBounds(_ con: Run, _ ecc: Run?, _ phase: Phase, _ eccentric: Phase?) -> (
    ClosedRange<Int>, ClosedRange<Double>
  ) {
    var first = min(con.first, ecc?.first ?? con.first)
    var last = max(con.last, ecc?.last ?? con.last)
    let left = min(phase.start.time, eccentric?.start.time ?? .infinity)
    let right = max(phase.end.time, eccentric?.end.time ?? -.infinity)
    while first > 0 && times[first - 1] >= left { first -= 1 }
    while last + 1 < times.count && times[last + 1] <= right { last += 1 }
    return (first...last, min(left, times[first])...max(right, times[last]))
  }
  /// computeRepMetrics
  func computeRepMetrics(_ ecc: Run?, _ con: Run, _ upFirst: Bool) -> RepMetrics? {
    guard var phase = concentricTurns(ecc, con) else { return nil }
    let eccentric = ecc.flatMap { eccentricPhase($0, con, phase) }
    let drop = eccentric.map { -$0.travel }
    var observed = phase
    var (bottom, top): (Turn?, Turn?) = (phase.start, phase.end)

    var peak = concentricPeak(con, phase)
    var uncertain = false
    var adjustment: ConcentricAdjustment?
    var tail: Double?
    if upFirst && !gaps.missingBetween(phase.start.time, phase.end.time) {
      if let win = pullWindow(phase, drop), win.end.time <= (eccentric?.start.time ?? .infinity) {
        let delay = win.start.time - phase.start.time
        let advance = phase.end.time - win.end.time
        if delay != 0 || advance != 0 {
          adjustment = ConcentricAdjustment(
            startSeconds: delay, endSeconds: advance,
            startCM: 100 * (win.start.y - phase.start.y), endCM: 100 * (phase.end.y - win.end.y))
          (phase.start, phase.end) = (win.start, win.end)
          if delay > 0 {
            phase.first = win.first
            bottom = nil
          }
          if advance != 0 {
            phase.last = win.last
            top = nil
          }
          peak = concentricPeak(con, phase)
        }
      } else {
        uncertain = true
      }
    }
    if let drop, let ecc, ecc.first < con.first, let cut = lockoutTail(phase, drop, peak) {
      tail = phase.end.time - times[cut]
      phase.last = cut
      phase.end = Turn(time: times[cut], y: levels[cut])
      top = nil
      peak = concentricPeak(con, phase)
    }
    if adjustment == nil { observed = phase }
    let device = deviceWindow(phase, bottom, top, upFirst, tail != nil)
    let (indices, bounds) = repBounds(con, ecc, phase, eccentric)
    let gapCount = gaps.gapTimes.filter { $0 >= phase.start.time && $0 <= phase.end.time }.count
    return RepMetrics(
      phase: phase, observed: observed, device: device, eccentric: eccentric,
      start: bounds.lowerBound, end: bounds.upperBound,
      peak: peak.isFinite ? peak : phase.mean,
      order: upFirst ? "con-first" : "ecc-first", adjustment: adjustment, uncertain: uncertain,
      tail: tail, gapCount: gapCount,
      qualityMedian: median(Array(quality[indices])), dwellDetected: dwellDetected(phase))
  }
}

extension Signal {
  /// computeRepMetrics (dwellDetected)
  private func dwellDetected(_ phase: Phase) -> Double {
    let still = vOn * Constants.dwellStillRatio
    let left = dwellEdge(phase.first, phase.last, still, 1)
    let right = dwellEdge(phase.last, phase.first, still, -1)
    return (times[left] - times[phase.first]) + (times[phase.last] - times[right])
  }

  /// dwellAround
  func dwellAround(_ turn: Int) -> Double {
    guard times.indices.contains(turn) else { return 0 }
    let left = dwellEdge(turn, 0, vOff, -1)
    let right = dwellEdge(turn, times.count - 1, vOff, 1)
    return max(0, times[right] - times[left])
  }

  /// dwellEdge
  private func dwellEdge(_ from: Int, _ limit: Int, _ still: Double, _ direction: Int) -> Int {
    var last = from
    var run = 0
    var index = from
    while direction > 0 ? index < limit : index > limit {
      index += direction
      if abs(velocity[index]) < still {
        last = index
        run = 0
      } else {
        run += 1
        if run > 2 { break }
      }
    }
    return last
  }

  /// stickingVelocity
  func stickingVelocity(_ phase: Phase) -> Double? {
    let bottom = levels[phase.first]
    let travel = levels[phase.last] - bottom
    guard phase.last > phase.first, travel > 0 else { return nil }
    let middle = (bottom + 0.15 * travel)...(bottom + 0.85 * travel)
    var minimum = Double.infinity
    for index in phase.first...phase.last where middle.contains(levels[index]) {
      minimum = min(minimum, movmean(index, bounded: false))
    }
    return minimum.isFinite ? minimum : nil
  }
}

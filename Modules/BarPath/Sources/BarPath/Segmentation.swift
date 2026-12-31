import Foundation

public struct Rejection: Codable, Sendable {
  public let reason: String
  public let time: Double
  public internal(set) var amp, rom, duration, asym: Double?
  public internal(set) var frames: Int?
  enum CodingKeys: String, CodingKey {
    case reason, amp, asym, frames
    case time = "at"
    case rom = "ROM"
    case duration = "d"
  }
}

struct Segments {
  var reps: [RepMetrics] = []
  var rejected: [Rejection] = []
}

/// percentile
func percentile(_ values: [Double], _ fraction: Double) -> Double {
  let sorted = values.sorted()
  let offset = clamp(fraction, 0, 1) * Double(values.count - 1)
  let lower = Int(floor(offset))
  let upper = Int(ceil(offset))
  return sorted[lower] + (sorted[upper] - sorted[lower]) * (offset - Double(lower))
}

extension Signal {
  /// segmentReps, rejoin after rebound and remove micro-movements.
  func connectedRuns(_ moving: [Run], _ home: Double, _ bandPre: Double) throws -> [Run] {
    let microCut = max(0.5 * bandPre, 3 * sigma)
    var connected: [Run] = []
    for upward in moving.reversed() {
      try Task.checkCancellation()
      if upward.dir == 1, let next = connected.last, next.dir == 1, connected.count >= 2 {
        let down = connected[connected.count - 2]
        let span = min(levels[next.last] - home, levels[down.first] - levels[down.last])
        if down.dir == -1 && abs(levels[down.last] - home) <= max(bandPre, 0.40 * span)
          && levels[upward.last] > home + Constants.dMerge
          && levels[next.last] > levels[upward.last] + Constants.dMerge
          && levels[next.first] >= levels[upward.last] - Constants.dMerge
          && !gaps.missingBetween(times[upward.last], times[next.first])
        {
          connected[connected.count - 1].first = upward.first
          continue
        }
      }
      connected.append(upward)
    }
    let filtered = connected.reversed().filter {
      abs(levels[$0.last] - levels[$0.first]) >= microCut
    }
    var joined: [Run] = []
    for curr in filtered.count < 2 ? moving : filtered {
      try Task.checkCancellation()
      if let prev = joined.last, prev.dir == curr.dir,
        times[curr.first] - times[prev.last] < Constants.tMerge,
        (home - levels[prev.last]) * Double(curr.dir) > Constants.dMerge
      {
        var low = levels[prev.last]
        var high = low
        for unit in stride(from: prev.last, through: curr.first, by: 1) {
          low = min(low, levels[unit])
          high = max(high, levels[unit])
        }
        if high - low < Constants.dMerge {
          joined[joined.count - 1].last = curr.last
          continue
        }
      }
      joined.append(curr)
    }
    return joined
  }

  /// segmentReps, UNRACK
  func unrack(_ moving: [Run], _ home: Double) -> Int? {
    guard moving.count >= 3, moving[0].dir == 1 else { return nil }
    let liftOff = moving[0]
    let lower = moving[1].dir == -1 && moving[2].dir == -1 ? 2 : 1
    guard lower + 1 < moving.count else { return nil }
    let descent = moving[lower]
    let press = moving[lower + 1]
    guard descent.dir == -1, press.dir == 1, abs(levels[liftOff.first] - home) <= Constants.dMerge,
      levels[descent.first] > home + Constants.dMerge,
      levels[descent.last] < home - Constants.dMerge,
      levels[press.last] > home + Constants.dMerge,
      levels[descent.first] - levels[descent.last] >= Constants.romMinM,
      levels[press.last] - levels[press.first] >= Constants.romMinM,
      times[descent.first] - times[liftOff.last] > Constants.tMerge,
      abs(horizontal[descent.first] - horizontal[liftOff.first]) >= 2 * Constants.dMerge,
      !gaps.missingBetween(times[liftOff.first], times[press.last])
    else { return nil }
    return lower
  }

  /// segmentReps, absolute gates and endpoint support
  func reject(_ rep: inout RepMetrics) -> Rejection? {
    let phase = rep.phase
    if phase.travel < Constants.romMinM {
      return Rejection(reason: "ROM_MIN", time: rep.start, rom: phase.travel)
    }
    if !Constants.phaseDuration.contains(phase.duration) {
      return Rejection(reason: "CON_DURATION", time: rep.start, duration: phase.duration)
    }
    if let duration = rep.eccentric?.duration, !Constants.phaseDuration.contains(duration) {
      return Rejection(reason: "ECC_DURATION", time: rep.start, duration: duration)
    }
    if rep.peak > Constants.maxRepSpeed { return Rejection(reason: "V_MAX", time: rep.start) }
    if rep.gapCount > 0 {
      return Rejection(reason: "GAP_IN_CONCENTRIC", time: rep.start, frames: rep.gapCount)
    }
    if let hole = gaps.holes.first(where: { $0.start < phase.end.time && $0.end > phase.start.time }
    ) {
      return Rejection(reason: "TIME_GAP_IN_CONCENTRIC", time: hole.start)
    }
    let bounds = rep.observed
    let slow = rep.peak < 2.5 * Constants.minSpeedOn
    let left = blocks.left[bounds.first]
    let right = blocks.right[bounds.first]
    let start = bounds.start.time
    let end = bounds.end.time
    let atLeft =
      bounds.first == left || start <= times[left] + Constants.clockEpsilon
      || !observedEdge(left, bounds.first, bounds.start, 1, slow)
    if atLeft || bounds.last >= right || end >= times[right] - Constants.clockEpsilon
      || !observedEdge(right, bounds.last, bounds.end, -1, slow)
    {
      return Rejection(reason: "UNOBSERVED_ENDPOINT", time: atLeft ? times[left] : times[right])
    }
    let support = Constants.windowSeconds + Constants.clockEpsilon
    rep.boundaryLimited =
      min(start - times[left], times[right] - end) < Constants.halfWindow
      || gaps.missingBetween(start - support, start) || gaps.missingBetween(end, end + support)
    return nil
  }

  /// segmentReps: relative travel gate.
  private func applyRelativeGate(_ result: inout Segments) {
    if result.reps.count >= Constants.relGateMinCandidates {
      let mid = median(result.reps.map { $0.phase.travel })
      result.reps = result.reps.filter { rep in
        let rom = rep.phase.travel
        if rom >= Constants.romRelLow * mid && rom <= Constants.romRelHigh * mid { return true }
        let reason = rom < Constants.romRelLow * mid ? "ROM_REL_LOW" : "ROM_REL_HIGH"
        result.rejected.append(Rejection(reason: reason, time: rep.start, rom: rom))
        return false
      }
    }
  }
  /// segmentReps: examine candidates in time order before the relative gate.
  private func evaluateCandidates(
    _ candidates: [(pair: Int, amp: Double)], _ moving: [Run], _ home: Double,
    _ reviewHome: Bool, _ result: inout Segments
  ) throws {
    var usedUpTo = -1
    for (pair, _) in candidates {
      try Task.checkCancellation()
      let first = moving[pair]
      let second = moving[pair + 1]
      let upFirst = first.dir == 1
      if pair <= usedUpTo {
        result.rejected.append(Rejection(reason: "OVERLAP", time: times[first.last]))
        continue
      }
      var con = upFirst ? first : second
      let down = upFirst ? second : first
      let ecc = Constants.phaseDuration.contains(times[down.last] - times[down.first]) ? down : nil
      if !upFirst, let ecc { con = lockBeforeExit(ecc, con) ?? beforeRack(con, home) }
      guard var rep = computeRepMetrics(ecc, con, upFirst) else {
        result.rejected.append(Rejection(reason: "DEGENERATE", time: times[con.first]))
        continue
      }
      if let rejection = reject(&rep) {
        result.rejected.append(rejection)
        continue
      }
      if let eccentric = rep.eccentric {
        let asym = travelAsymmetry(eccentric: -eccentric.travel, concentric: rep.phase.travel)
        if asym > Constants.eccAsymmetry {
          result.rejected.append(
            Rejection(reason: "ECC_ASYMMETRIC_DISCARDED", time: rep.start, asym: asym))
          rep.eccentric = nil
        }
      }
      rep.pauseDuration = dwellAround(first.last)
      rep.homeDwell = dwellAround(first.first)
      rep.stickV = stickingVelocity(rep.phase)
      rep.reviewHome = reviewHome
      usedUpTo = pair + 1
      result.reps.append(rep)
    }
  }

  /// segmentReps
  func segmentReps() throws -> Segments {
    var result = Segments()
    let runs = try buildRuns()
    let rawMoves = runs.filter { $0.dir != 0 }.count
    let tol = max(2 * sigma, 1e-12)
    let merged = try mergeSameDirection(runs)
    let all = try merged.filter { $0.dir != 0 }.map { run in
      try Task.checkCancellation()
      let start = snapIndex(run.first, run.dir == -1, tol)
      let end = snapIndex(run.last, run.dir != -1, tol)
      return end > start ? Run(dir: run.dir, first: start, last: end) : run
    }
    var home = try findHomeLevel()
    /// segmentReps (turns)
    func turns(_ moving: [Run]) -> [(pair: Int, amp: Double)] {
      moving.indices.dropLast().compactMap { index in
        moving[index].dir != moving[index + 1].dir
          ? (index, abs(levels[moving[index].last] - home)) : nil
      }
    }
    let initial = turns(all)
    if initial.isEmpty { return result }
    let bandPre = 0.4 * percentile(initial.map { $0.amp }, 0.75)
    var moving = try connectedRuns(all, home, bandPre)
    if let lower = unrack(moving, home) {
      result.rejected.append(Rejection(reason: "UNRACK", time: times[moving[0].first]))
      moving.removeFirst(lower)
    }
    var pairs = turns(moving)
    if pairs.isEmpty { return result }
    var band = max(0.4 * percentile(pairs.map { $0.amp }, 0.75), 3 * sigma, 0.02)
    var reviewHome = false
    if rawMoves == 2, all.count == 2, pairs.count == 1, pairs[0].amp < band,
      let recovered = roundTripHome(all)
    {
      home = recovered
      reviewHome = true
      pairs = turns(moving)
      band = max(0.4 * pairs[0].amp, 3 * sigma, 0.02)
    }
    let candidates = pairs.filter { pair, amp in
      if amp >= band { return true }
      result.rejected.append(
        Rejection(reason: "HOME_BAND", time: times[moving[pair].last], amp: amp))
      return false
    }
    try evaluateCandidates(candidates, moving, home, reviewHome, &result)
    applyRelativeGate(&result)
    return result
  }
}

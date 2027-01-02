import Foundation

/// computeVelocityLoss
func computeVelocityLoss(_ values: [Double?]) -> (pct: Double?, support: String?) {
  let speeds = values.compactMap { $0 }
  let count = speeds.count
  guard count == values.count, count >= 2, speeds.allSatisfy({ $0.isFinite && $0 > 0 }) else {
    return (nil, nil)
  }
  if count < 4 { return ((1 - speeds[count - 1] / speeds[0]) * 100, "first_last") }
  let first = (speeds[0] + speeds[1]) / 2
  let last = (speeds[count - 2] + speeds[count - 1]) / 2
  return ((1 - last / first) * 100, "ends2")
}

struct Confidence {
  let level: String
  let score: Double
  let reasons: [String]
}

/// confidenceForSet
func confidenceForSet(_ reps: [RepMetrics]) -> (RepMetrics, [String], [String]) -> Confidence {
  let rom = reps.map { $0.phase.travel }
  let mid = median(rom)
  let unstable =
    rom.count >= Constants.confRomMinReps && mid > 0
    && ((rom.max() ?? 0) - (rom.min() ?? 0)) / mid > Constants.confRomSpread
  return { rep, extraHard, extraSoft in
    var hard: [String] = []
    var soft: [String] = []
    if rep.boundaryLimited { hard.append("BOUNDARY") }
    if rep.uncertain { hard.append("PULL_UNCERTAIN") }
    if rep.reviewHome { hard.append("HOME_REVIEW") }
    if rep.gapCount > 0 { hard.append("TRACK_GAP") }
    if unstable {
      let deviation = abs(rep.phase.travel - mid) / mid
      if deviation > Constants.confRomDeviation {
        hard.append("ROM_OUTLIER")
      } else if deviation < Constants.confRomDeviation {
        soft.append("ROM_UNSTABLE_SET")
      }
    }
    let agrees =
      rep.device.map { $0.mean > 0 && rep.phase.mean / $0.mean >= Constants.confWindowRatio }
      ?? false
    if !agrees { soft.append("WINDOW_DISAGREE") }
    if rep.qualityMedian == nil { soft.append("NO_QUALITY") }
    hard += extraHard
    soft += extraSoft
    let score =
      hard.isEmpty
      ? (soft.isEmpty ? 1.0 : Double(max(40, 60 - 5 * (soft.count - 1))) / 100)
      : Double(max(0, 20 - 5 * (hard.count - 1))) / 100
    return Confidence(
      level: !hard.isEmpty ? "low" : !soft.isEmpty ? "medium" : "high", score: score,
      reasons: hard + soft)
  }
}

extension Analysis {
  /// selectReps
  func selectReps(_ expected: Int?) -> [RepMetrics] {
    let reps = segments.reps
    guard let expected, reps.count > expected else { return reps }
    // Swift sort is stable. Remove by original index, including tied travel values.
    let sorted = reps.indices.sorted { reps[$0].phase.travel < reps[$1].phase.travel }
    let extra = reps.count - expected
    let limit = 0.70 * median(sorted.dropFirst(extra).map { reps[$0].phase.travel })
    if reps[sorted[extra - 1]].phase.travel >= limit { return reps }
    let removed = Set(sorted.prefix(extra))
    return reps.indices.filter { !removed.contains($0) }.map { reps[$0] }
  }

  /// repDoubts
  func repDoubts(_ track: Track, _ rep: RepMetrics) throws -> [String] {
    var clipped = false
    var count = 0
    var dim = 0
    for (index, sample) in track.samples.enumerated() {
      if index.isMultiple(of: 1024) { try Task.checkCancellation() }
      if sample.time < rep.start || sample.time > rep.end { continue }
      clipped = clipped || sample.partial
      count += 1
      if track.dark[index] { dim += 1 }
    }
    var reasons: [String] = []
    if clipped { reasons.append("outOfFrame") }
    if dim > count / 2 { reasons.append("dark") }
    return reasons
  }

  /// analyze (shooting doubts and set-wide soft reasons)
  private func groupReasons(_ track: Track, _ scale: Scale, _ count: RepCount)
    -> ([String], [String])
  {
    var doubts: [String] = []
    var group: [String] = []
    if track.compressed { doubts.append("compressed") }
    if track.cameraUnstable { doubts.append("unstable") }
    if let angle = track.offAxisDeg, angle > 30 { doubts.append("oblique") }
    if let rim = scale.rimRadiusPx, abs(scale.userRadiusPx - rim) > 0.10 * scale.userRadiusPx {
      group.append("SCALE_SUSPECT")
    }
    if !count.matches { group.append("COUNT_MISMATCH") }

    return (doubts, group)
  }
  /// analyze, after analyzeTracked
  func report(
    _ plan: MeasurementPlan, _ track: Track, _ scale: Scale
  ) throws -> BarMeasurement {
    let request = plan.request
    let expected = request.expectedReps
    let detected = segments.reps.count
    let selected = selectReps(expected)
    let used = selected.count
    let count = RepCount(
      detected: detected, expected: expected, used: used,
      matches: expected == nil || expected == used, constrained: used != detected)
    let (doubts, group) = groupReasons(track, scale, count)
    let first = request.startSeconds
    let classify = confidenceForSet(selected)
    let reps = try selected.map { rep -> Repetition in
      try Task.checkCancellation()
      let local = try repDoubts(track, rep)
      let bottom = rep.phase.start.time - first
      let top = rep.phase.end.time - first
      let travel = rep.phase.travel * 100
      var hard: [String] = []
      if !doubts.isEmpty || !local.isEmpty { hard.append("SHOOTING") }
      if travel > (request.lift == "bench" ? 60 : 85) { hard.append("ROM_IMPLAUSIBLE") }
      let confidence = classify(rep, hard, group)
      return Repetition(
        start: min(rep.start - first, bottom), bottom: bottom, top: top,
        end: max(rep.end - first, top), mean: rep.phase.mean, travelCM: travel,
        meanThreshold: rep.device?.mean,
        thresholdStart: rep.device.map { $0.start.time - first },
        thresholdEnd: rep.device.map { $0.end.time - first },
        confidence: confidence.level, confidenceScore: confidence.score,
        confidenceReasons: confidence.reasons,
        order: rep.order,
        concentricAdjustment: rep.adjustment, lockoutTailTrimmed: rep.tail == nil ? nil : true,
        lockoutTailSeconds: rep.tail, doubts: local)
    }
    let loss = computeVelocityLoss(reps.map { $0.mean })
    let thresholdLoss = computeVelocityLoss(reps.map { $0.meanThreshold })
    let usual = request.lift == "deadlift" ? "con-first" : "ecc-first"
    let conflict = reps.contains { $0.order != usual }
    let incomplete = segments.rejected.contains {
      ["GAP_IN_CONCENTRIC", "TIME_GAP_IN_CONCENTRIC", "UNOBSERVED_ENDPOINT"].contains($0.reason)
    }
    let review =
      !count.matches || !doubts.isEmpty || conflict || incomplete
      || reps.contains { $0.confidence != "high" || !$0.doubts.isEmpty }
    return BarMeasurement(
      engineVersion: "0.3.2-spike", metricVersion: "barpath-v5", sameVideoOnly: true,
      reps: reps, count: count, frames: frames, doubts: doubts, requiresReview: review,
      velocityLossPct: loss.pct, velocityLossSupport: loss.support,
      velocityLossPctThreshold: thresholdLoss.pct,
      diagnostics: diagnostics(plan, track, scale, conflict))
  }
}

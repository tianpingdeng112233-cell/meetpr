import Foundation

struct Analysis {
  let signal: Signal
  let segments: Segments
  let frames: [MotionFrame]
  let validCount: Int
  let noiseGain, support, qMin: Double
}

extension BarPath {
  /// resolveScale
  static func resolveScale(_ samples: [Sample], _ cal: Calibration) -> Scale {
    let rim = samples.first { ($0.rimRadiusPx ?? 0) > 0 }?.rimRadiusPx
    return Scale(
      userRadiusPx: cal.radius, usedRadiusPx: cal.radius, policy: "user",
      rimRadiusPx: rim, rimSpread: nil, rimSupportFrames: rim == nil ? 0 : 1)
  }

  /// analyze (PTS and lost positions)
  private static func observationGaps(_ samples: [Sample]) throws -> Gaps {
    // timeline already applies timingErrorOf / scanTimingErrors before tracking.
    var gaps = Gaps()
    let clock = samples.map { $0.time }
    let maxStep = max(4 * median(diffArray(clock)), Constants.halfWindow)
    for index in clock.indices {
      if index.isMultiple(of: 1024) { try Task.checkCancellation() }
      if !samples[index].valid {
        gaps.gapTimes.append(clock[index])
        if samples[index].partial { gaps.exits.append(clock[index]) }
      }
      if index > 0 && clock[index] - clock[index - 1] > maxStep + 1e-9 {
        gaps.holes.append((clock[index - 1], clock[index]))
      }
    }
    return gaps
  }
  /// vbt-engine.js analyze, including analyzeTracked and the measurement report.
  static func analyze(_ plan: MeasurementPlan, _ track: Track) throws -> BarMeasurement {
    try Task.checkCancellation()
    guard !track.trackLost else { try rejectMeasurement(.trackLost) }
    let scale = resolveScale(track.samples, plan.calibration)
    let meters = plan.request.diameterM / (2 * scale.usedRadiusPx)
    let analysis = try analyze(track.samples, plan.meta, plan.request.startSeconds, meters)
    return try analysis.report(plan, track, scale)
  }

  /// analyze: robust lower bound for tracking quality.
  private static func qualityFloor(_ qualities: [Double]) -> Double {
    let mid = median(qualities)
    let mad = median(qualities.map { abs($0 - mid) })
    return clamp(mid - 3 * 1.4826 * mad, 0.10, 0.30)
  }

  /// analyze
  static func analyze(
    _ samples: [Sample], _ source: FrameMetadata, _ start: Double, _ meters: Double
  )
    throws -> Analysis
  {
    try Task.checkCancellation()
    let gaps = try observationGaps(samples)
    // toPhysical
    let physical = samples.filter { $0.valid && $0.x != nil && $0.y != nil }
    guard physical.count >= 8, let originX = physical.first?.x, let originY = physical.first?.y
    else {
      try rejectMeasurement(.noReps)
    }
    try Task.checkCancellation()
    let qualities = physical.map { $0.gamma }
    let qMin = qualityFloor(qualities)
    try Task.checkCancellation()
    let rawTimes = physical.map { $0.time }
    let rawY = physical.compactMap { $0.y }.map { -($0 - originY) * meters }
    let rawX = physical.compactMap { $0.x }.map { ($0 - originX) * meters }
    let rawBlocks = try gaps.observationBlocks(rawTimes)
    var masks = try classifyPositions(rawY, rawBlocks)
    try masks.rejectExcursions(rawTimes, rawY, qualities, rawBlocks)
    let clean = physical.indices.filter { masks.keep[$0] }
    guard clean.count >= 8 else { try rejectMeasurement(.noReps) }
    let times = clean.map { rawTimes[$0] }
    let y = clean.map { rawY[$0] }
    let blocks = clean.count == physical.count ? rawBlocks : try gaps.observationBlocks(times)
    let vertical = try derivative(times, y, blocks)
    let lateral = try derivative(times, clean.map { rawX[$0] }, blocks)
    let noise = try masks.quietNoise(times, y, blocks, gaps)
    let vOn = max(Constants.minSpeedOn, 5 * (noise * vertical.noiseGain))
    let signal = Signal(
      times: times, levels: vertical.levels, velocity: vertical.velocity,
      horizontal: lateral.levels, raw: y, quality: clean.map { qualities[$0] },
      blocks: blocks, gaps: gaps, sigma: noise, vOn: vOn, vOff: 0.4 * vOn,
      incompleteRaw: clean.count != samples.count)
    let segments = try signal.segmentReps()
    guard !segments.reps.isEmpty else { try rejectMeasurement(.noReps) }
    var pos = 0
    let frames = try samples.enumerated().map { index, sample -> MotionFrame in
      if index.isMultiple(of: 1024) { try Task.checkCancellation() }
      let time = sample.time - start
      guard pos < times.count, times[pos] == sample.time else {
        return MotionFrame(time: time, valid: false, x: nil, y: nil, velocity: nil)
      }
      defer { pos += 1 }
      return MotionFrame(
        time: time, valid: true, x: (originX + lateral.levels[pos] / meters) / Double(source.width),
        y: (originY - vertical.levels[pos] / meters) / Double(source.height),
        velocity: vertical.support[pos] >= 2 ? vertical.velocity[pos] : nil)
    }
    try Task.checkCancellation()
    return Analysis(
      signal: signal, segments: segments, frames: frames, validCount: physical.count,
      noiseGain: vertical.noiseGain, support: median(vertical.support.map(Double.init)), qMin: qMin)
  }
}

extension Analysis {
  /// tracker-core.js and vbt-engine.js analyze, diagnostics
  func diagnostics(
    _ plan: MeasurementPlan, _ track: Track, _ scale: Scale,
    _ conflict: Bool
  ) -> Diagnostics {
    let source = plan.meta
    let request = plan.request
    let cal = plan.calibration
    let circle = cal.circle
    let origin = track.samples[plan.seed]
    let x = origin.x ?? cal.x
    let y = origin.y ?? cal.y
    let shift = v8Hypot(x - cal.x, y - cal.y)
    let seed = Seed(
      inputX: circle.x, inputY: circle.y, inputRadius: circle.radius,
      usedX: shift > 0 ? x / Double(source.width) : circle.x,
      usedY: shift > 0 ? y / Double(source.height) : circle.y, usedRadius: circle.radius,
      snapped: shift > 0, shiftRatio: shift / cal.radius, radiusRatio: 1)
    let intervals = diffArray(signal.times)
    let interval = median(intervals)
    let low = percentile(intervals, 0.05)
    let high = percentile(intervals, 0.95)
    let errors = plan.clock.errors
    let count = track.samples.count
    let dropped = max(0, count - validCount)
    let adjustments = segments.reps.enumerated().compactMap { index, rep in
      var adjustment = rep.adjustment
      adjustment?.index = index + 1
      return adjustment
    }
    let tails = segments.reps.enumerated().compactMap { index, rep in
      rep.tail.map { LockoutTail(index: index + 1, seconds: $0) }
    }
    return Diagnostics(
      faceMotionPairs: 0, unobservedIntervals: signal.gaps.holes.count,
      inputSamples: count + errors.count, timedSamples: count, usableTimingSamples: count,
      timingInvalidFrames: errors.count,
      timingErrors: errors, validSamples: validCount, usedSamples: signal.times.count,
      droppedFrames: dropped,
      dropRate: Double(dropped) / Double(count), trackingGapFrames: signal.gaps.gapTimes.count,
      dtMedian: interval, dtP05: low, dtP95: high, nominalFps: 1 / interval,
      isVFR: (high - low) / interval > 0.15,
      sigmaY: signal.sigma, sigmaV: signal.sigma * noiseGain, vOn: signal.vOn, vOff: signal.vOff,
      sgWindowSeconds: Constants.windowSeconds, sgNEquivalent: support,
      sgPolyOrder: Constants.polyOrder, sgNoiseGain: noiseGain,
      qMin: qMin, metersPerPixel: request.diameterM / (2 * scale.usedRadiusPx),
      deltaM: Constants.phaseDeltaM,
      repOrder: segments.reps[0].order,
      concentricAdjustments: adjustments, lockoutTails: tails,
      rejectedCandidates: segments.rejected,
      scale: scale, seedTime: origin.time, lift: request.lift, seed: seed, orderConflict: conflict)
  }
}

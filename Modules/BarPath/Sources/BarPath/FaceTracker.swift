import Foundation

final class FaceTracker {
  private var outer: Window
  private var local: Window?
  let offAxisDeg: Double?

  /// FaceTracker
  init(_ source: GraySource, _ bytes: [UInt8], _ cal: Calibration, _ time: Double) throws {
    let gray = try grayLevels(bytes)
    let width = source.width
    let height = source.height
    let size = cal.radius
    let initial = try Self.initialTemplate(gray, width, height, cal)
    let gradient = try Gradient(gray, width, height, cal.x, cal.y, ceil(1.25 * size) + 2)
    let hub = try gradient.locateHub(cal.x, cal.y, size)
    let rim = try gradient.inspectRim(cal.x, cal.y, size)
    offAxisDeg = rim.map { acos($0.aspect) * 180 / Double.pi }
    let inner = min(Constants.faceMinAxisPx, Int(0.75 * size))
    let patch = FaceMask(width, height, inner, Constants.maskAspect)
    var x = cal.x
    var y = cal.y
    var offsetX = 0.0
    var offsetY = 0.0
    var (mask, seed) = initial
    var rotationSize = size
    var localSeed: Template?
    if let center = patch.template(gray, hub.x, hub.y),
      min(hub.x, Double(width) - hub.x) >= Double(patch.half),
      patch.hasTexture(gray, hub.x, hub.y),
      try patch.matchFace(gray, center, hub.x, hub.y).psr >= Constants.psrSoft
    {
      if !hub.aligned {
        offsetX = x - hub.x
        offsetY = y - hub.y
      }
      x = hub.x
      y = hub.y
      (mask, seed) = patch.nestedTemplate(gray, hub, size, center)
      rotationSize = Double(mask.radius)
      if rim == nil && mask.radius > inner { localSeed = center }
    }
    let first = Sample(
      time: time, valid: true, x: x + offsetX, y: y + offsetY, radius: size,
      rimRadiusPx: rim?.radius)
    outer = Window(
      x: x, y: y, radius: size, offsetX: offsetX, offsetY: offsetY, mask: mask, seed: seed,
      key: seed,
      rotation: Rotation(gray, width, height, x, y, rotationSize), lastTime: time, samples: [first])
    if let localSeed {
      local = Window(
        x: x, y: y, radius: size, offsetX: offsetX, offsetY: offsetY, mask: patch,
        seed: localSeed, key: localSeed,
        rotation: Rotation(gray, width, height, x, y, Double(inner) / 0.75),
        lastTime: time, samples: [first])
    }
  }

  /// FaceTracker (seed and border fallback)
  private static func initialTemplate(
    _ gray: [Double], _ width: Int, _ height: Int, _ cal: Calibration
  )
    throws -> (FaceMask, Template)
  {
    let x = cal.x
    let y = cal.y
    let size = cal.radius
    let available = min(x, Double(width) - x)
    guard available >= Constants.circleAspectMin * size else { try rejectMeasurement(.badCircle) }
    let radius = roundedPixel(Constants.maskRadius * size)
    var mask = FaceMask(
      width, height, radius, min(Constants.maskAspect, available / Double(radius)))
    var seed = mask.template(gray, x, y)
    if seed == nil && available < size { try rejectMeasurement(.badCircle) }
    let margin = v8Hypot(x - Double(roundedPixel(x)), y - Double(roundedPixel(y)))
    if (seed == nil || Double(radius) + margin > size) && !mask.circleHasContrast(gray, x, y, size)
    {
      try rejectMeasurement(.noTexture)
    }
    if seed == nil {
      mask = FaceMask(width, height, Int(ceil(size)) + 1, 1)
      seed = mask.template(gray, x, y)
    }
    guard let seed, mask.hasTexture(gray, x, y) else { try rejectMeasurement(.noTexture) }
    return (mask, seed)
  }

  /// FaceTracker.step
  func step(_ bytes: [UInt8], _ time: Double) throws {
    let gray = try grayLevels(bytes)
    try local?.track(gray, time)
    try outer.track(gray, time)
  }

  /// FaceTracker.observations
  private func observations() throws -> Window {
    guard let local, !local.stopped else { return outer }
    var since: Double?
    var conflict = false
    var lost = 0
    var localLost = 0
    var weak = 0
    var low = Double.infinity
    var high = -Double.infinity
    var localLow = Double.infinity
    var localHigh = -Double.infinity
    for (sample, other) in zip(outer.samples, local.samples) {
      try Task.checkCancellation()
      if let y = sample.y {
        low = min(low, y)
        high = max(high, y)
      } else {
        lost += 1
      }
      if let y = other.y {
        localLow = min(localLow, y)
        localHigh = max(localHigh, y)
      } else {
        localLost += 1
      }
      if other.gammaAnchor < Constants.gammaSoft { weak += 1 }
      if let y = sample.y, let inner = other.y, sample.gammaAnchor < Constants.gammaSoft,
        other.gammaAnchor >= Constants.gammaSoft, abs(y - inner) > Double(local.mask.radius)
      {
        if since == nil { since = sample.time }
        if let since, sample.time - since >= Constants.windowSeconds { conflict = true }
      } else {
        since = nil
      }
    }
    if localLost > lost || localHigh - localLow <= Double(Constants.seedSearch) { return outer }
    if weak == 0 && (high - low <= Double(Constants.seedSearch) || localLost < lost) {
      return local
    }
    return conflict && localHigh - localLow > high - low ? local : outer
  }

  /// FaceTracker.finish
  func finish() throws -> (frames: [Sample], aborted: Bool) {
    let selected = try observations()
    return (selected.samples, selected.stopped)
  }
}

private struct Window {
  var x, y: Double
  let radius, offsetX, offsetY: Double
  let mask: FaceMask
  let seed: Template
  var key: Template
  var rotation: Rotation?
  var lastTime: Double
  var samples: [Sample]
  var stopped = false
  var lostSince, lastInterval: Double?
  var velocityX = 0.0, velocityY = 0.0

  /// FaceTracker.track (consecutive loss)
  private mutating func lose(_ time: Double) {
    velocityX = 0
    velocityY = 0
    if lostSince == nil { lostSince = time }
    if let lostSince, time > lostSince + Constants.abortLostSeconds { stopped = true }
  }
  /// FaceTracker.track: extrapolate the last velocity across a PTS gap.
  private mutating func predictionFactors(_ interval: Double) -> (factor: Double, periods: Double) {
    var periods = 1.0
    if let lastInterval, interval >= 1.5 * lastInterval { periods = interval / lastInterval }
    let speed = v8Hypot(velocityX, velocityY)
    let factor = min(periods, 2 * radius / (speed == 0 ? 1 : speed))
    if periods == 1 || interval >= Constants.halfWindow { lastInterval = interval }
    return (factor, periods)
  }

  /// FaceTracker.track: avoid learning horizontal occlusion as a new template.
  private mutating func updateKey(_ gray: [Double], _ quality: Double, _ anchor: Match) {
    if quality < Constants.keepKey, let candidate = mask.template(gray, x, y),
      !(anchor.quality > Constants.gammaSoft && quality < Constants.anchorFull
        && mask.horizontalOcclusion(key, candidate))
    {
      key = candidate
    }
  }

  /// FaceTracker.track (timeline has already rejected bad timestamps)
  mutating func track(_ gray: [Double], _ time: Double) throws {
    var sample = Sample(time: time, valid: false, gamma: 0, gammaAnchor: 0)
    defer { samples.append(sample) }
    let interval = time - lastTime
    lastTime = time
    if stopped { return }
    let (factor, periods) = predictionFactors(interval)
    let predictedX = x + factor * velocityX
    let predictedY = y + factor * velocityY
    let match = try mask.matchFace(gray, key, predictedX, predictedY)
    let anchor = try mask.matchFace(
      gray, seed, match.x, match.y, searchX: Constants.seedSearch, searchY: Constants.seedSearch)
    let gain = clamp((anchor.quality - Constants.gammaSoft) / Constants.anchorRange, 0, 1)
    var nextX = match.x + gain * (anchor.x - match.x)
    var nextY = match.y + gain * (anchor.y - match.y)
    sample.gamma = gain > 0 ? max(match.quality, anchor.quality) : match.quality
    sample.gammaAnchor = anchor.quality
    if sample.gamma >= Constants.gammaLost, let rotated = rotation?.rotatedSeed(gray, nextX, nextY)
    {
      nextX = rotated.x
      nextY = rotated.y
      sample.gammaAnchor = rotated.quality
    }
    let centerX = nextX + offsetX
    let centerY = nextY + offsetY
    sample.partial =
      centerX < radius || centerX + radius > Double(mask.width)
      || centerY < radius || centerY + radius > Double(mask.height)
    let atEdge =
      abs(nextX - predictedX) >= Double(Constants.searchX)
      || abs(nextY - predictedY) >= Double(Constants.searchY)
    if !sample.gamma.isFinite || sample.gamma < Constants.gammaLost
      || (atEdge && sample.gamma < Constants.anchorFull && match.psr < Constants.psrSoft)
    {
      lose(time)
      return
    }
    lostSince = nil
    velocityX = 0.7 * (nextX - x) / periods + 0.3 * velocityX
    velocityY = 0.7 * (nextY - y) / periods + 0.3 * velocityY
    x = nextX
    y = nextY
    updateKey(gray, sample.gamma, anchor)
    sample.valid = true
    sample.x = centerX
    sample.y = centerY
    sample.radius = radius
  }
}

extension FaceMask {
  /// FaceTracker: choose the outer template in the nested pair.
  fileprivate func nestedTemplate(_ gray: [Double], _ hub: Hub, _ size: Double, _ center: Template)
    -> (FaceMask, Template)
  {
    let x = hub.x
    let y = hub.y
    let inner = radius
    var span = Double(inner)
    while Double(roundedPixel(span * sqrt(2.0))) <= size { span *= sqrt(2.0) }
    let available = min(x, Double(width) - x)
    let large = FaceMask(
      width, height, roundedPixel(span),
      min(Constants.maskAspect, available / Double(roundedPixel(span))))
    guard let template = large.template(gray, x, y) else { return (self, center) }
    return (large, template)
  }
}

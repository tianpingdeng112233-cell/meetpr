import Foundation

extension Gradient {
  /// outerEllipse.perimeter
  func perimeter(_ x: Double, _ y: Double, _ radius: Double, _ aspect: Double) -> Double {
    if x - aspect * radius < 1 || x + aspect * radius > Double(width - 2) || y - radius < 1
      || y + radius > Double(height - 2)
    {
      return 0
    }
    var total = 0.0
    var arc = 0.0
    var support = 0.0
    for (cursor, pair) in Self.directions.enumerated() {
      let (cosine, sine) = pair
      let index =
        roundedPixel(y + radius * sine) * width + roundedPixel(x + radius * aspect * cosine)
      let dot = horizontal[index] * cosine + vertical[index] * aspect * sine
      let power =
        (horizontal[index] * horizontal[index] + vertical[index] * vertical[index])
        * (cosine * cosine + aspect * aspect * sine * sine)
      let value = power < 1024 ? 0 : clamp(dot / 96, -1, 1) * (dot * dot / power)
      total += abs(value)
      arc += abs(value)
      if cursor % 8 == 7 {
        support += min(4, arc)
        arc = 0
      }
    }
    return (support + total) * radius
  }
  /// outerEllipse: scan radii outside the initial projection.
  func rimProfile(_ initial: Ellipse, _ step: Double, _ point: Ellipse, _ limitR: Double) throws
    -> [Ellipse]
  {
    let centerX = initial.x
    let centerY = initial.y
    let initialRadius = initial.radius
    let aspect = initial.aspect
    let limit = 2 * step
    var profile: [Ellipse] = []
    let increment = Double(max(1, roundedPixel(initialRadius / 32)))
    for radius in stride(from: point.radius + 1, through: limitR + increment, by: increment) {
      var peak = Ellipse(x: centerX, y: centerY, radius: radius, aspect: aspect, score: 0)
      var axis = max(Constants.circleAspectMin, aspect - 0.16)
      while axis <= min(1.02, aspect + 0.16) {
        try Task.checkCancellation()
        let shiftX = min(initialRadius / 4, radius * axis - initialRadius * aspect + step)
        for y in stride(from: centerY - limit, through: centerY + limit, by: increment) {
          try Task.checkCancellation()
          let start = centerX - floor(shiftX / increment) * increment
          for x in stride(from: start, through: centerX + shiftX, by: increment) {
            let score = rimVotes(x, y, radius, axis, 1).votes
            if score > peak.score {
              peak = Ellipse(x: x, y: y, radius: radius, aspect: axis, score: score)
            }
          }
        }
        axis += increment / radius
      }
      profile.append(peak)
    }
    return profile
  }
}

extension GrayImage {
  /// outerEllipse
  func outerEllipse(_ centerX: Double, _ centerY: Double, _ initialRadius: Double, _ aspect: Double)
    throws -> Ellipse
  {
    let limitR = min(
      Double(width) / 2, Double(height) / 2, centerY + initialRadius / 4,
      Double(height) - centerY + initialRadius / 4)
    let reach = ceil(1.1 * limitR + initialRadius / 4) + 7
    let gradient = try Gradient(gray, width, height, centerX, centerY, reach)
    var point = Ellipse(x: centerX, y: centerY, radius: initialRadius, aspect: aspect, score: 0)
    let step = Double(max(1, roundedPixel(initialRadius / 25)))
    let limit = 2 * step
    var axis = max(0.50, aspect - 0.16)
    while axis <= min(1.02, aspect + 0.16) {
      try Task.checkCancellation()
      for radius in stride(
        from: floor(0.88 * initialRadius), through: 1.4 * initialRadius, by: step)
      {
        for y in stride(from: centerY - limit, through: centerY + limit, by: step) {
          for x in stride(from: centerX - limit, through: centerX + limit, by: step) {
            let score = gradient.perimeter(x, y, radius, axis)
            if score > point.score {
              point = Ellipse(x: x, y: y, radius: radius, aspect: axis, score: score)
            }
          }
        }
      }
      axis += 0.04
    }
    let initial = Ellipse(x: centerX, y: centerY, radius: initialRadius, aspect: aspect, score: 0)
    let profile = try gradient.rimProfile(initial, step, point, limitR)
    for index in stride(from: profile.count - 2, to: 0, by: -1) {
      let ring = profile[index]
      if ring.score < 2.0 / 3 || ring.score <= profile[index - 1].score
        || ring.score < profile[index + 1].score
      {
        continue
      }
      let span = ring.radius * min(1, ring.aspect)
      if span <= point.radius * min(1, point.aspect)
        || profile.prefix(index).contains(where: {
          $0.score > ring.score && $0.radius * min(1, $0.aspect) >= span
        })
      {
        continue
      }
      let support = gradient.rimVotes(ring.x, ring.y, ring.radius, ring.aspect, 2).votes
      let probe = ring.radius + Double(max(3, roundedPixel(0.08 * ring.radius)))
      let outside = gradient.rimVotes(ring.x, ring.y, probe, ring.aspect, 2).votes
      if support > 0.5 && support >= Constants.circleSeedAnchoredLocalContrastMin * outside {
        return ring
      }
    }
    return point
  }
}

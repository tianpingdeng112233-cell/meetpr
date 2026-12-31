import Foundation

struct Hub {
  var x, y: Double
  var aligned = false
}

struct Rim {
  let radius, aspect, votes, strength: Double
}

/// circleTrig
func circleTrig(_ count: Int) -> [(Double, Double)] {
  (0..<count).map { index in
    let angle = 2 * Double.pi * (Double(index) + 0.5) / Double(count)
    return (cos(angle), sin(angle))
  }
}

/// interpolateGradient
func interpolateGradient(_ buffer: [Double], _ width: Int, _ index: Int, _ x: Double, _ y: Double)
  -> Double
{
  let upper = buffer[index] + x * (buffer[index + 1] - buffer[index])
  let lower = buffer[index + width] + x * (buffer[index + width + 1] - buffer[index + width])
  return upper + y * (lower - upper)
}

struct Gradient {
  let width, height: Int
  let horizontal, vertical: [Double]

  /// sobelBox (Int truncates like |0 within image bounds)
  init(_ gray: [Double], _ width: Int, _ height: Int, _ x: Double, _ y: Double, _ reach: Double)
    throws
  {
    self.width = width
    self.height = height
    // inspectRim, plateCandidates and outerEllipse all pass Float32Array buffers.
    var horizontal = Array(repeating: 0.0, count: gray.count)
    var vertical = horizontal
    let left = max(1, Int(x - reach))
    let right = min(width - 2, Int(x + reach))
    let top = max(1, Int(y - reach))
    let bottom = min(height - 2, Int(y + reach))
    for row in stride(from: top, through: bottom, by: 1) {
      if row.isMultiple(of: 16) { try Task.checkCancellation() }
      for column in stride(from: left, through: right, by: 1) {
        let index = row * width + column
        let upper = index - width
        let lower = index + width
        let lhs = gray[upper - 1] + 2 * gray[index - 1] + gray[lower - 1]
        let rhs = gray[upper + 1] + 2 * gray[index + 1] + gray[lower + 1]
        horizontal[index] = Double(Float(rhs - lhs))
        let above = gray[upper - 1] + 2 * gray[upper] + gray[upper + 1]
        let below = gray[lower - 1] + 2 * gray[lower] + gray[lower + 1]
        vertical[index] = Double(Float(below - above))
      }
    }
    self.horizontal = horizontal
    self.vertical = vertical
  }

  // circleAngleInFold: 12 sectors of 8 samples each
  static let folds =
    [circleTrig(96)]
    + [0, 1].map { fold in
      circleTrig(96).enumerated().compactMap { index, pair in index / 8 % 2 == fold ? pair : nil }
    }

  struct Votes { let votes, strength, signed: Double }

  /// rimVotes
  func rimVotes(_ x: Double, _ y: Double, _ radius: Double, _ aspect: Double, _ fold: Int = 0)
    -> Votes
  {
    guard x - radius * aspect >= 1, x + radius * aspect < Double(width - 2),
      y - radius >= 1, y + radius < Double(height - 2)
    else { return Votes(votes: .nan, strength: 0, signed: 0) }
    var total = 0.0
    var strength = 0.0
    var signed = 0.0
    let angles = Self.folds[fold]
    for (cosine, sine) in angles {
      let col = x + radius * aspect * cosine
      let row = y + radius * sine
      let index = Int(row) * width + Int(col)
      let fracX = col - floor(col)
      let fracY = row - floor(row)
      let gradX = interpolateGradient(horizontal, width, index, fracX, fracY)
      let gradY = interpolateGradient(vertical, width, index, fracX, fracY)
      let normal = gradX * cosine + gradY * aspect * sine
      let power = normal * normal / (cosine * cosine + aspect * aspect * sine * sine)
      if power >= 1024 && power >= 0.75 * (gradX * gradX + gradY * gradY) {
        let weight = min(1, sqrt(power) / 64)
        total += weight
        strength += sqrt(power)
        signed += normal < 0 ? -weight : weight
      }
    }
    return Votes(votes: total / Double(angles.count), strength: strength, signed: signed)
  }

  /// inspectRim
  func inspectRim(_ x: Double, _ y: Double, _ radius: Double) throws -> Rim? {
    var best: Rim?
    var size = floor(1.25 * radius)
    while size >= 0.75 * radius {
      try Task.checkCancellation()
      if let best, best.radius - size > 2 { break }
      var axis = size
      while axis >= Constants.circleAspectMin * size {
        let ring = rimVotes(x, y, size, axis / size)
        if ring.votes >= 0.7
          && (ring.votes > (best?.votes ?? 0)
            || (ring.votes == best?.votes && ring.strength > (best?.strength ?? 0)))
        {
          best = Rim(radius: size, aspect: axis / size, votes: ring.votes, strength: ring.strength)
        }
        axis -= 1
      }
      size -= 1
    }
    return best
  }

  /// locateHub
  func locateHub(_ x: Double, _ y: Double, _ radius: Double) throws -> Hub {
    let reach = min(2 * radius / 9, Double(Constants.faceMinAxisPx) / 2)
    let limit = min(radius / 3, Double(Constants.faceMinAxisPx))
    var best = 0.0
    var hub = Hub(x: x, y: y)
    for row in stride(from: ceil(y - reach), through: y + reach, by: 1) {
      try Task.checkCancellation()
      for col in stride(from: ceil(x - reach), through: x + reach, by: 1) {
        let distance = hypot(x - col, y - row)
        if distance > reach { continue }
        var score = 0.0
        var first = 0.0
        var paired = false
        for size in stride(from: 3.0, through: limit, by: 1) {
          let ring = rimVotes(col, row, size, Constants.maskAspect)
          if !(ring.votes > 0) { continue }
          score += ring.signed * ring.signed
          if abs(ring.signed) >= 0.7 * 96 {
            if first == 0 { first = size }
            if size - first > 2 { paired = true }
          }
        }
        if distance > reach / 2 {
          let falloff = cos(Double.pi * (distance / reach - 0.5))
          score *= falloff * falloff
        }
        if score > best {
          best = score
          hub = Hub(x: col, y: row, aligned: paired && distance <= radius / 9)
        }
      }
    }
    return hub
  }
}

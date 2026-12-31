import Foundation

/// suggestCircle returns a drawing hint until the user confirms a PlateCircle.
public struct CircleSuggestion: Codable, Sendable {
  public let time, x, y, radius: Double
  /// Horizontal to vertical semiaxis ratio, capped at 1. The vertical radius is relative to width.
  public let aspect: Double
}

/// Convert one frame in batches so cancellation can interrupt large inputs.
func grayLevels(_ bytes: [UInt8]) throws -> [Double] {
  var levels: [Double] = []
  levels.reserveCapacity(bytes.count)
  for index in bytes.indices {
    if index.isMultiple(of: 16384) { try Task.checkCancellation() }
    levels.append(Double(bytes[index]))
  }
  return levels
}

struct GrayImage {
  let width, height: Int
  let gray: [Double]

  /// downsample2
  func downsample2() throws -> GrayImage {
    let cols = width / 2
    let rows = height / 2
    var output = [Double](repeating: 0, count: cols * rows)
    for row in 0..<rows {
      if row.isMultiple(of: 16) { try Task.checkCancellation() }
      let above = max(0, 2 * row - 1) * width
      let center = 2 * row * width
      let below = center + width
      for col in 0..<cols {
        let left = max(0, 2 * col - 1)
        let mid = 2 * col
        let right = mid + 1
        let top = gray[above + left] + 2 * gray[above + mid] + gray[above + right]
        let middle = gray[center + left] + 2 * gray[center + mid] + gray[center + right]
        let bottom = gray[below + left] + 2 * gray[below + mid] + gray[below + right]
        output[row * cols + col] = Double(Float((top + 2 * middle + bottom) / 16))
      }
    }
    return GrayImage(width: cols, height: rows, gray: output)
  }
}

struct Ellipse {
  var x, y, radius, aspect, score: Double
}

extension BarPath {
  /// suggestCircle: sample at most 15 frames.
  private static func sparseFrames(_ source: GraySource, _ indices: [Int], _ count: Int)
    async throws -> ([(index: Int, image: GrayImage)], Int)
  {
    var frames: [(index: Int, image: GrayImage)] = []
    var scale = 1
    for cursor in 0..<count {
      let index = indices[roundedPixel(Double(cursor * (indices.count - 1)) / Double(count - 1))]
      let bytes = try await source.frameAt(index)
      var frame = GrayImage(
        width: source.width, height: source.height, gray: try grayLevels(bytes))
      scale = 1
      while max(frame.width, frame.height) > 384 {
        try Task.checkCancellation()
        frame = try frame.downsample2()
        scale *= 2
      }
      // Uint8ClampedArray uses ties-to-even, unlike Math.round.
      let image = GrayImage(
        width: frame.width, height: frame.height,
        gray: frame.gray.map { clamp($0.rounded(.toNearestOrEven), 0, 255) })
      frames.append((index, image))
    }
    return (frames, scale)
  }
  /// suggestCircle: score cross-frame support.
  private static func supportedCandidate(
    _ source: GraySource, _ frames: [(index: Int, image: GrayImage)]
  ) async throws -> (Ellipse, Int)? {
    var change = [UInt8](repeating: 0, count: frames[0].image.gray.count)
    for index in change.indices {
      if index.isMultiple(of: 1024) { try Task.checkCancellation() }
      var lower = 255.0
      var upper = 0.0
      for frame in frames {
        lower = min(lower, frame.image.gray[index])
        upper = max(upper, frame.image.gray[index])
      }
      change[index] = UInt8(upper - lower)
    }
    var all: [(candidate: Ellipse, index: Int)] = []
    for (index, image) in frames {
      try Task.checkCancellation()
      for candidate in try image.plateCandidates(change) { all.append((candidate, index)) }
      await Task.yield()
    }
    try Task.checkCancellation()
    var best: (Ellipse, Int)?
    var value = 0.0
    for (point, index) in all {
      var support = 0.0
      for (other, cursor) in all {
        if source.times[index] == source.times[cursor]
          || abs(other.radius - point.radius) > point.radius * 0.15
          || abs(other.x - point.x) > point.radius || abs(other.y - point.y) < point.radius / 2
        {
          continue
        }
        support = max(support, other.score)
      }
      let score = point.score * sqrt(support)
      if score > value {
        best = (point, index)
        value = score
      }
    }
    return best
  }
  /// suggestCircle: sparse sampling and cross-frame support, then refine only the best frame.
  public static func suggestCircle(
    _ source: GraySource, startSeconds: Double = 0,
    endSeconds: Double = .greatestFiniteMagnitude
  ) async throws -> CircleSuggestion? {
    try Task.checkCancellation()
    let indices = try source.metadata.timeline(startSeconds, endSeconds).indices
    let count = min(15, indices.count)
    if count < 2 { return nil }
    let (frames, scale) = try await sparseFrames(source, indices, count)
    let best = try await supportedCandidate(source, frames)
    try Task.checkCancellation()
    guard let (winner, index) = best else { return nil }
    let bytes = try await source.frameAt(index)
    var image = GrayImage(width: source.width, height: source.height, gray: try grayLevels(bytes))
    var factor = 1
    while factor * 2 < scale {
      image = try image.downsample2()
      factor *= 2
    }
    let ratio = Double(scale / factor)
    let outer = try image.outerEllipse(
      winner.x * ratio, winner.y * ratio, winner.radius * ratio, winner.aspect)
    let width = Double(source.width)
    let height = Double(source.height)
    let multiplier = Double(factor)
    try Task.checkCancellation()
    guard outer.radius * multiplier <= width / 2, outer.score > 0 else { return nil }
    return CircleSuggestion(
      time: source.times[index], x: outer.x * multiplier / width, y: outer.y * multiplier / height,
      radius: outer.radius * multiplier / width, aspect: min(1, outer.aspect))
  }
}

private struct Edge {
  let x, y, gradX, gradY, weight: Double
}

extension Gradient {
  // plateCandidates: suppress non-maximal gradients along the normal.
  fileprivate func edges(_ change: [UInt8]) throws -> [Edge] {
    var edges: [Edge] = []
    /// plateCandidates (gradient power)
    func power(_ index: Int) -> Double {
      horizontal[index] * horizontal[index] + vertical[index] * vertical[index]
    }
    for y in stride(from: 2, to: height - 2, by: 1) {
      try Task.checkCancellation()
      for x in stride(from: 2, to: width - 2, by: 1) {
        let index = y * width + x
        if change[index] < 12 { continue }
        let unit = horizontal[index]
        let verticalValue = vertical[index]
        let size = power(index)
        if size < 1024 { continue }
        let step = abs(unit) > abs(verticalValue) ? 1 : width
        if size < power(index - step) || size <= power(index + step) { continue }
        edges.append(
          Edge(
            x: Double(x), y: Double(y), gradX: unit, gradY: verticalValue,
            weight: min(1, sqrt(size) / 160)))
      }
    }
    return edges
  }

  // plateCandidates.score
  /// score
  func score(_ change: [UInt8], _ x: Double, _ y: Double, _ radius: Double, _ aspect: Double)
    -> Double
  {
    if x - aspect * radius < 1 || x + aspect * radius >= Double(width - 1) || y - radius < 1
      || y + radius >= Double(height - 1)
    {
      return 0
    }
    var signed = 0.0
    var total = 0.0
    var moving = 0.0
    for (cosine, sine) in Self.directions {
      let index =
        roundedPixel(y + radius * sine) * width + roundedPixel(x + aspect * radius * cosine)
      let radial = clamp(horizontal[index] * cosine + vertical[index] * sine, -160, 160)
      signed += radial
      total += abs(radial)
      if change[index] >= 12 { moving += 1 }
    }
    if total < 64 * 32 || moving < 16 { return 0 }
    return abs(signed) * sqrt(radius * moving / 64)
  }
}

extension GrayImage {
  /// plateCandidates: collect bins at or above the four-vote cutoff in index order.
  private func appendPeaks(
    _ votes: [Double], _ low: Int, _ aspect: Double, _ peaks: inout [Ellipse]
  ) throws {
    let cols = (width + 1) / 2
    let cells = cols * ((height + 1) / 2)
    for index in votes.indices {
      if index.isMultiple(of: 16384) { try Task.checkCancellation() }
      if votes[index] < 4 { continue }
      let cell = index % cells
      peaks.append(
        Ellipse(
          x: Double(cell % cols) * 2 + 0.5, y: Double(cell / cols) * 2 + 0.5,
          radius: Double(low + index / cells), aspect: aspect, score: votes[index]))
    }
  }

  /// plateCandidates: vote along edge normals.
  private func votePeaks(_ edges: [Edge]) throws -> [Ellipse] {
    let side = min(width, height)
    let low = max(8, roundedPixel(Double(side) / 16))
    let high = side / 3
    if low > high { return [] }
    let cols = (width + 1) / 2
    let cells = cols * ((height + 1) / 2)
    var peaks: [Ellipse] = []
    for aspect in [1.0, 0.86, 0.70, 0.56] {
      var votes = [Double](repeating: 0, count: (high - low + 1) * cells)
      for (index, edge) in edges.enumerated() {
        if index % 256 == 0 { try Task.checkCancellation() }
        let unit = edge.gradX
        let verticalValue = edge.gradY
        let norm = sqrt(aspect * aspect * unit * unit + verticalValue * verticalValue)
        let shiftX = aspect * aspect * unit / norm
        let shiftY = verticalValue / norm
        for sign in [1.0, -1] {
          for size in low...high {
            let radius = Double(size)
            let x = edge.x + sign * shiftX * radius
            let y = edge.y + sign * shiftY * radius
            if y < radius || y >= Double(height) - radius || x < radius * aspect
              || x >= Double(width) - radius * aspect
            {
              break
            }
            let cell = Int(y / 2) * cols + Int(x / 2)
            let index = (size - low) * cells + cell
            // Float32Array rounds on each write, after adding the Double weight.
            votes[index] = Double(Float(votes[index] + edge.weight))
          }
        }
      }
      try appendPeaks(votes, low, aspect, &peaks)
    }
    var comparisons = 0
    try peaks.sort {
      comparisons += 1
      if comparisons.isMultiple(of: 4096) { try Task.checkCancellation() }
      return $0.score > $1.score
    }
    return peaks
  }
  /// plateCandidates
  func plateCandidates(_ change: [UInt8]) throws -> [Ellipse] {
    let gradient = try Gradient(gray, width, height, 0, 0, Double(max(width, height)))
    let edges = try gradient.edges(change)
    if edges.count < 24 { return [] }
    let peaks = try votePeaks(edges)
    var found: [Ellipse] = []
    for point in peaks.prefix(64) {
      try Task.checkCancellation()
      if found.contains(where: {
        v8Hypot($0.x - point.x, $0.y - point.y) < point.radius / 4
          && abs($0.radius - point.radius) < point.radius / 4
      }) {
        continue
      }
      var best = point
      best.score = 0
      for aspect in [point.aspect, point.aspect - 0.05, point.aspect + 0.05] where aspect <= 1.02 {
        for radius in stride(from: point.radius - 2, through: point.radius + 2, by: 1) {
          for y in [point.y - 1, point.y, point.y + 1] {
            for x in [point.x - 1, point.x, point.x + 1] {
              let score = gradient.score(change, x, y, radius, aspect)
              if score > best.score {
                best = Ellipse(x: x, y: y, radius: radius, aspect: aspect, score: score)
              }
            }
          }
        }
      }
      if best.score > 0 { found.append(best) }
      if found.count >= 6 { break }
    }
    return found
  }
}

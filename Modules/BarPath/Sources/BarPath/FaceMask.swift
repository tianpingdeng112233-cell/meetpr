import Foundation

struct Template {
  var pixels: [Double]
  let offsetX, offsetY: Double
}

struct Match {
  let x, y, quality, psr: Double
}

struct FaceMask {
  let width, height, radius, half: Int
  let columns, rows, offsets: [Int]

  /// faceMask
  init(_ width: Int, _ height: Int, _ radius: Int, _ aspect: Double) {
    self.width = width
    self.height = height
    self.radius = radius
    half = Int(aspect * Double(radius))
    var columns: [Int] = []
    var rows: [Int] = []
    for row in -radius...radius {
      let span = Int(aspect * sqrt(Double(radius * radius - row * row)))
      for col in -span...span {
        columns.append(col)
        rows.append(row)
      }
    }
    let indices = stride(from: 0, to: rows.count, by: max(1, rows.count / 3500))
    self.columns = indices.map { columns[$0] }
    self.rows = indices.map { rows[$0] }
    offsets = indices.map { rows[$0] * width + columns[$0] }
  }

  /// template / correlation (edge padding)
  private func paddedIndex(_ x: Int, _ y: Int, _ index: Int) -> Int {
    clamp(y + rows[index], 0, height - 1) * width + clamp(x + columns[index], 0, width - 1)
  }

  /// template
  func template(_ gray: [Double], _ x: Double, _ y: Double) -> Template? {
    let col = roundedPixel(x)
    let row = roundedPixel(y)
    let count = Double(offsets.count)
    var pixels = offsets.indices.map { gray[paddedIndex(col, row, $0)] }
    let sum = pixels.reduce(0, +)
    var energy = 0.0
    for index in pixels.indices {
      pixels[index] -= sum / count
      energy += pixels[index] * pixels[index]
    }
    guard energy >= count * Constants.minPatchVariance else { return nil }
    let norm = sqrt(energy)
    for index in pixels.indices { pixels[index] /= norm }
    return Template(pixels: pixels, offsetX: x - Double(col), offsetY: y - Double(row))
  }

  /// correlation. Keep the three accumulators in mask order even in optimized builds.
  func correlation(_ gray: [Double], _ pixels: [Double], _ x: Int, _ y: Int) -> Double {
    let base = y * width + x
    let count = Double(pixels.count)
    var sum = 0.0
    var squares = 0.0
    var dot = 0.0
    if x >= half && x + half < width && y >= radius && y + radius < height {
      var index = 0
      while index < pixels.count {
        let value = gray[base + offsets[index]]
        sum += value
        squares += value * value
        dot += value * pixels[index]
        index += 1
      }
    } else {
      for index in pixels.indices {
        let value = gray[paddedIndex(x, y, index)]
        sum += value
        squares += value * value
        dot += value * pixels[index]
      }
    }
    let energy = squares - sum * sum / count
    return energy >= count * Constants.minPatchVariance ? dot / sqrt(energy) : 0
  }

  /// matchFace
  func matchFace(
    _ gray: [Double], _ patch: Template, _ x: Double, _ y: Double,
    searchX: Int = Constants.searchX, searchY: Int = Constants.searchY
  ) throws -> Match {
    let left = roundedPixel(x - patch.offsetX) - searchX
    let top = roundedPixel(y - patch.offsetY) - searchY
    let cols = 2 * searchX + 1
    var scores = [Double](repeating: 0, count: cols * (2 * searchY + 1))
    var best = 0
    for index in scores.indices {
      if index.isMultiple(of: cols) { try Task.checkCancellation() }
      scores[index] = correlation(gray, patch.pixels, left + index % cols, top + index / cols)
      if scores[index] > scores[best] { best = index }
    }
    let center = searchY * cols + searchX
    if scores[center] >= Constants.anchorFull
      && scores[center] >= scores[best] - (1 - Constants.keepKey)
    {
      best = center
      for row in -1...1 {
        for col in -1...1 {
          let index = center + row * cols + col
          if scores[index] > scores[best] { best = index }
        }
      }
    }
    let col = best % cols
    let row = best / cols
    // subpixelParabola
    func subpixelParabola(_ step: Int) -> Double {
      let minus = scores[best - step]
      let plus = scores[best + step]
      let denominator = minus - 2 * scores[best] + plus
      guard denominator < -1e-12 else { return 0 }
      let delta = 0.5 * (minus - plus) / denominator
      return abs(delta) <= 0.5 ? delta : 0
    }
    return Match(
      x: Double(left + col) + patch.offsetX + (col > 0 && col < cols - 1 ? subpixelParabola(1) : 0),
      y: Double(top + row) + patch.offsetY
        + (row > 0 && row < 2 * searchY ? subpixelParabola(cols) : 0),
      quality: scores[best], psr: computePSR(scores, cols, best))
  }

  /// computePSR
  func computePSR(_ scores: [Double], _ cols: Int, _ peak: Int) -> Double {
    let side = scores.indices.filter {
      abs($0 % cols - peak % cols) > 2 || abs($0 / cols - peak / cols) > 2
    }
    guard side.count >= 8 else { return 0 }
    let mean = side.reduce(0) { $0 + scores[$1] } / Double(side.count)
    var squares = 0.0
    for index in side {
      let value = scores[index] - mean
      squares += value * value
    }
    let deviation = sqrt(squares / Double(side.count))
    let ratio = (scores[peak] - mean) / deviation
    return deviation > 1e-6 && ratio.isFinite ? ratio : 0
  }

  /// hasTexture
  func hasTexture(_ gray: [Double], _ x: Double, _ y: Double) -> Bool {
    var horizontal = 0.0
    var vertical = 0.0
    var cross = 0.0
    for index in offsets.indices {
      let col = roundedPixel(x) + columns[index]
      let row = roundedPixel(y) + rows[index]
      if col <= 0 || row <= 0 || col >= width - 1 || row >= height - 1
        || abs(columns[index]) + 1 > half || abs(rows[index]) + 1 > radius
      {
        continue
      }
      let pos = row * width + col
      let gradX = gray[pos + 1] - gray[pos - 1]
      let gradY = gray[pos + width] - gray[pos - width]
      horizontal += gradX * gradX
      vertical += gradY * gradY
      cross += gradX * gradY
    }
    return horizontal * vertical > cross * cross
  }

  /// horizontalOcclusion
  func horizontalOcclusion(_ key: Template, _ candidate: Template) -> Bool {
    var bands = [Double](repeating: 0, count: 2 * radius + 1)
    var total = 0.0
    var band = 0.0
    for index in rows.indices {
      let diff = candidate.pixels[index] - key.pixels[index]
      bands[rows[index] + radius] += diff * diff
      total += diff * diff
    }
    let height = (bands.count + 4) / 5
    for index in bands.indices {
      band += bands[index]
      if index >= height { band -= bands[index - height] }
      if band > total / 2 { return true }
    }
    return false
  }

  /// circleHasContrast
  func circleHasContrast(_ gray: [Double], _ x: Double, _ y: Double, _ size: Double) -> Bool {
    var count = 0.0
    var sum = 0.0
    var squares = 0.0
    for row in Int(ceil(y - size))...min(height - 1, Int(y + size)) {
      let delta = Double(row) - y
      let span = sqrt(max(0, size * size - delta * delta))
      for col in stride(
        from: max(0, Int(ceil(x - span))), through: min(width - 1, Int(x + span)), by: 1)
      {
        let value = gray[row * width + col]
        count += 1
        sum += value
        squares += value * value
      }
    }
    return squares - sum * sum / count >= count * Constants.minPatchVariance
  }
}

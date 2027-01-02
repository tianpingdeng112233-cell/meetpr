import Foundation

/// invertSquare
func invertSquare(_ matrix: [Double], _ count: Int) -> [Double]? {
  let width = 2 * count
  var work = [Double](repeating: 0, count: count * width)
  for index in 0..<count {
    let start = index * width
    work.replaceSubrange(
      start..<(start + count), with: matrix[(index * count)..<((index + 1) * count)])
    work[start + count + index] = 1
  }
  for index in 0..<count {
    var pivot = index
    for pos in (index + 1)..<count
    where abs(work[pos * width + index]) > abs(work[pivot * width + index]) {
      pivot = pos
    }
    if abs(work[pivot * width + index]) < 1e-300 { return nil }
    if pivot != index {
      for cursor in 0..<width { work.swapAt(index * width + cursor, pivot * width + cursor) }
    }
    let divisor = work[index * width + index]
    for cursor in 0..<width { work[index * width + cursor] /= divisor }
    for pos in 0..<count where pos != index {
      let factor = work[pos * width + index]
      if factor == 0 { continue }
      for cursor in 0..<width {
        work[pos * width + cursor] -= factor * work[index * width + cursor]
      }
    }
  }
  return (0..<count).flatMap { row in work[(row * width + count)..<((row + 1) * width)] }
}

struct Derivative {
  var levels, velocity: [Double]
  var support: [Int]
  var noiseGain: Double
}

/// derivative: normal equations for a local polynomial on the actual time axis.
private func localPolynomial(_ tau: [Double], _ scale: Double, _ y: [Double], _ loIndex: Int) -> (
  [Double], [Double]
)? {
  let size = min(Constants.polyOrder + 1, tau.count)
  var gram = [Double](repeating: 0, count: size * size)
  var rhs = [Double](repeating: 0, count: size)
  var powers = rhs
  for cursor in tau.indices {
    let normalized = tau[cursor] / scale
    var power = 1.0
    for pos in 0..<size {
      powers[pos] = power
      power *= normalized
    }
    for pos in 0..<size {
      rhs[pos] += powers[pos] * y[loIndex + cursor]
      for column in 0..<size { gram[pos * size + column] += powers[pos] * powers[column] }
    }
  }
  guard let inv = invertSquare(gram, size) else { return nil }
  return (inv, rhs)
}

/// derivative
func derivative(_ times: [Double], _ y: [Double], _ blocks: Blocks) throws -> Derivative {
  var result = Derivative(
    levels: y, velocity: Array(repeating: 0, count: times.count),
    support: Array(repeating: 0, count: times.count), noiseGain: 0)
  var gains: [Double] = []
  var lower = 0
  var upper = 0
  for index in times.indices {
    try Task.checkCancellation()
    let left = blocks.left[index]
    let right = blocks.right[index]
    if lower < left {
      lower = left
      upper = left
    }
    while lower < index && times[index] - times[lower] > Constants.halfWindow * (1 + 1e-9) {
      lower += 1
    }
    while upper < right && times[upper + 1] - times[index] <= Constants.halfWindow * (1 + 1e-9) {
      upper += 1
    }
    upper = max(upper, index)
    var loIndex = lower
    var hiIndex = upper
    while hiIndex - loIndex + 1 < Constants.polyOrder + 2 && (loIndex > left || hiIndex < right) {
      let before = loIndex > left ? times[index] - times[loIndex - 1] : Double.infinity
      let after = hiIndex < right ? times[hiIndex + 1] - times[index] : Double.infinity
      if before <= after { loIndex -= 1 } else { hiIndex += 1 }
    }
    let tau = times[loIndex...hiIndex].map { $0 - times[index] }
    result.support[index] = tau.count
    guard tau.count >= 2, let scale = tau.map(abs).max(), scale > 0 else { continue }
    let size = min(Constants.polyOrder + 1, tau.count)
    guard let (inv, rhs) = localPolynomial(tau, scale, y, loIndex) else { continue }
    var constant = 0.0
    var linear = 0.0
    for pos in 0..<size {
      constant += inv[pos] * rhs[pos]
      linear += inv[size + pos] * rhs[pos]
    }
    result.levels[index] = constant
    if inv[size + 1] > 0 { gains.append(sqrt(inv[size + 1]) / scale) }
    result.velocity[index] = linear / scale
  }
  result.noiseGain = gains.isEmpty ? 0 : median(gains)
  return result
}

struct Blocks {
  var left, right: [Int]
}

struct Gaps {
  var gapTimes: [Double] = []
  var exits: [Double] = []
  var holes: [(start: Double, end: Double)] = []

  /// observationBlocks
  func observationBlocks(_ times: [Double]) throws -> Blocks {
    var result = Blocks(
      left: Array(repeating: 0, count: times.count),
      right: Array(repeating: times.count - 1, count: times.count))
    var first = 0
    var gap = 0
    var hole = 0
    for index in times.indices.dropFirst() {
      if index.isMultiple(of: 1024) { try Task.checkCancellation() }
      while gap < gapTimes.count && gapTimes[gap] <= times[index - 1] { gap += 1 }
      while hole < holes.count && holes[hole].end <= times[index - 1] { hole += 1 }
      if (gap < gapTimes.count && gapTimes[gap] < times[index])
        || (hole < holes.count && holes[hole].start < times[index])
      {
        for cursor in first..<index { result.right[cursor] = index - 1 }
        first = index
      }
      result.left[index] = first
    }
    return result
  }

  /// missingBetween
  func missingBetween(_ left: Double, _ right: Double) -> Bool {
    gapTimes.contains { $0 >= left && $0 <= right }
      || holes.contains { $0.end > left && $0.start < right }
  }
}

/// estimateSigmaY
func estimateSigmaY(_ times: [Double], _ levels: [Double], _ blocks: Blocks) throws -> Double {
  if times.count < 6 { return 0.002 }
  var best = Double.infinity
  for index in times.indices {
    if index.isMultiple(of: 32) { try Task.checkCancellation() }
    var cursor = index
    while cursor < blocks.right[index]
      && times[cursor + 1] - times[index] <= 0.4 + Constants.clockEpsilon
    {
      cursor += 1
    }
    let size = Double(cursor - index + 1)
    if size < 5 { continue }
    var sumT = 0.0
    var sumY = 0.0
    var stt = 0.0
    var sty = 0.0
    for pos in index...cursor {
      let x = times[pos] - times[index]
      let y = levels[pos] - levels[index]
      sumT += x
      sumY += y
      stt += x * x
      sty += x * y
    }
    let den = size * stt - sumT * sumT
    let slope = den != 0 ? (size * sty - sumT * sumY) / den : 0
    let intercept = (sumY - slope * sumT) / size
    var squares = 0.0
    for pos in index...cursor {
      let residual = levels[pos] - levels[index] - (slope * (times[pos] - times[index]) + intercept)
      squares += residual * residual
    }
    best = min(best, sqrt(squares / max(1, size - 2)))
  }
  return best.isFinite ? best : 0.002
}

struct Masks {
  var keep, borderline: [Bool]

  /// quietNoise
  func quietNoise(_ times: [Double], _ y: [Double], _ blocks: Blocks, _ gaps: Gaps) throws -> Double
  {
    try Task.checkCancellation()
    if borderline.contains(true) {
      var indices: [Int] = []
      var offset = 0
      for index in keep.indices {
        if index.isMultiple(of: 1024) { try Task.checkCancellation() }
        guard keep[index] else { continue }
        if !borderline[index] { indices.append(offset) }
        offset += 1
      }
      if indices.count >= 8 && indices.count < times.count {
        let selected = indices.map { times[$0] }
        return try estimateSigmaY(selected, indices.map { y[$0] }, gaps.observationBlocks(selected))
      }
    }
    return try estimateSigmaY(times, y, blocks)
  }
}

/// classifyPositions
func classifyPositions(_ levels: [Double], _ blocks: Blocks) throws -> Masks {
  let minDeviation = 0.00025 + 1e-12
  var masks = Masks(
    keep: Array(repeating: true, count: levels.count),
    borderline: Array(repeating: false, count: levels.count))
  for index in levels.indices {
    if index.isMultiple(of: 128) { try Task.checkCancellation() }
    let loIndex = max(blocks.left[index], index - Constants.hampelHalf)
    let hiIndex = min(blocks.right[index], index + Constants.hampelHalf)
    let sub = Array(levels[loIndex...hiIndex])
    let med = median(sub)
    let sigma = 1.4826 * median(sub.map { abs($0 - med) })
    let residual = abs(levels[index] - med)
    var spike = sigma > 0 && residual > Constants.hampelNSigma * sigma
    if spike && residual <= minDeviation {
      masks.borderline[index] = true
      spike = false
    }
    if sigma == 0 && residual > minDeviation {
      spike = index > loIndex && index < hiIndex
      for cursor in loIndex...hiIndex
      where cursor != index && abs(levels[cursor] - med) > minDeviation { spike = false }
    }
    masks.keep[index] = !spike
  }
  return masks
}

extension Masks {
  /// analyze, stages 3a and 3b
  mutating func rejectExcursions(
    _ times: [Double], _ y: [Double], _ quality: [Double], _ blocks: Blocks
  ) throws {
    var qLeft = 0
    var qRight = 0
    for index in 1..<(times.count - 1) {
      if index.isMultiple(of: 16) { try Task.checkCancellation() }
      if blocks.left[index] == index || blocks.right[index] == index { continue }
      let before = times[index] - times[index - 1]
      let after = times[index + 1] - times[index]
      if before <= 0 || after <= 0 { continue }
      let speedA = (y[index] - y[index - 1]) / before
      let speedB = (y[index + 1] - y[index]) / after
      if abs(speedA) > Constants.physSpeedLimit && abs(speedB) > Constants.physSpeedLimit {
        keep[index] = false
      }
      let acceleration = abs(speedB - speedA) / ((before + after) / 2)
      if acceleration + 1e-6 < Constants.accelLimit { continue }
      qLeft = max(qLeft, blocks.left[index])
      qRight = max(qRight, qLeft)
      while qLeft < index
        && times[index] - times[qLeft] > Constants.qualityBaselineSeconds + Constants.clockEpsilon
      { qLeft += 1 }
      while qRight <= blocks.right[index]
        && times[qRight] - times[index] <= Constants.qualityBaselineSeconds + Constants.clockEpsilon
      {
        qRight += 1
      }
      let baseline = median(Array(quality[qLeft..<qRight]))
      let near = (qLeft..<qRight).filter {
        abs(times[$0] - times[index]) <= Constants.excursionWindowSeconds + Constants.clockEpsilon
      }
      if baseline > 0
        && near.contains(where: { quality[$0] < Constants.qualityCollapseRel * baseline })
      {
        for cursor in near { keep[cursor] = false }
      }
    }
  }
}

import Foundation

struct Rotation {
  struct Point {
    let x, y, value, gradX, gradY, turn: Double
  }
  let width, height: Int
  let radius, mean, energy: Double
  let points: [Point]
  let inverse: [Double]
  var angle = 0.0
  static let aspect = Constants.maskAspect

  /// rotationModel
  init?(_ gray: [Double], _ width: Int, _ height: Int, _ x: Double, _ y: Double, _ size: Double) {
    self.width = width
    self.height = height
    radius = floor(0.75 * size)
    guard x - radius >= 2, x + radius < Double(width - 2), y - radius >= 2,
      y + radius < Double(height - 2)
    else { return nil }
    let aspect = Self.aspect
    var points: [Point] = []
    var sum = 0.0
    var squares = 0.0
    var (sumXX, sumXY, sumYY) = (0.0, 0.0, 0.0)
    var (sumXT, sumYT, sumTT) = (0.0, 0.0, 0.0)
    let offsets = stride(
      from: -Int(radius), through: Int(radius), by: max(2, Int(ceil(radius / 16))))
    for row in offsets {
      for col in offsets {
        let localX = Double(roundedPixel(x) + col) - x
        let localY = Double(roundedPixel(y) + row) - y
        let scaled = localX / aspect
        if scaled * scaled + localY * localY > radius * radius { continue }
        let idx = (roundedPixel(y) + row) * width + roundedPixel(x) + col
        let gradX = (gray[idx + 1] - gray[idx - 1]) / 2
        let gradY = (gray[idx + width] - gray[idx - width]) / 2
        let turn = gradY * localX / aspect - gradX * aspect * localY
        points.append(
          Point(x: localX, y: localY, value: gray[idx], gradX: gradX, gradY: gradY, turn: turn))
        sum += gray[idx]
        squares += gray[idx] * gray[idx]
        sumXX += gradX * gradX
        sumXY += gradX * gradY
        sumYY += gradY * gradY
        sumXT += gradX * turn
        sumYT += gradY * turn
        sumTT += turn * turn
      }
    }
    let adjXX = sumYY * sumTT - sumYT * sumYT
    let adjXY = sumXT * sumYT - sumXY * sumTT
    let adjXT = sumXY * sumYT - sumXT * sumYY
    let adjYY = sumXX * sumTT - sumXT * sumXT
    let adjYT = sumXY * sumXT - sumXX * sumYT
    let adjTT = sumXX * sumYY - sumXY * sumXY
    let det = sumXX * adjXX + sumXY * adjXY + sumXT * adjXT
    guard det > 1e-6 * sumXX * sumYY * sumTT else { return nil }
    self.points = points
    mean = sum / Double(points.count)
    energy = squares - sum * sum / Double(points.count)
    inverse = [adjXX, adjXY, adjXT, adjYY, adjYT, adjTT].map { $0 / det }
  }

  /// rotatedSeed
  mutating func rotatedSeed(_ gray: [Double], _ x: Double, _ y: Double) -> Match? {
    guard x - radius >= 5, x + radius < Double(width - 5), y - radius >= 5,
      y + radius < Double(height - 5)
    else { return nil }
    var centerX = x
    var centerY = y
    var angle = self.angle
    let aspect = Self.aspect
    let count = Double(points.count)
    var values = [Double](repeating: 0, count: points.count)
    for iteration in 0...5 {
      let cosine = cos(angle)
      let sine = sin(angle)
      var (sum, squares, dot) = (0.0, 0.0, 0.0)
      for (index, point) in points.enumerated() {
        let col = centerX + cosine * point.x - aspect * sine * point.y
        let row = centerY + sine * point.x / aspect + cosine * point.y
        let pos = Int(floor(row)) * width + Int(floor(col))
        guard pos >= 0, pos + width + 1 < gray.count else { return nil }
        let value = interpolateGradient(gray, width, pos, col - floor(col), row - floor(row))
        values[index] = value
        sum += value
        squares += value * value
        dot += value * (point.value - mean)
      }
      let scale = squares - sum * sum / count
      guard scale > 0 else { return nil }
      let quality = dot / sqrt(scale * energy)
      if iteration == 5 {
        guard quality >= Constants.keepKey else { return nil }
        self.angle = angle
        return abs(angle) * radius > 0.5
          ? Match(x: centerX, y: centerY, quality: quality, psr: 0) : nil
      }
      let gain = sqrt(energy / scale)
      var (rhsX, rhsY, rhsT) = (0.0, 0.0, 0.0)
      for (index, point) in points.enumerated() {
        let residual = point.value - mean - gain * (values[index] - sum / count)
        rhsX += residual * point.gradX
        rhsY += residual * point.gradY
        rhsT += residual * point.turn
      }
      let moveX = inverse[0] * rhsX + inverse[1] * rhsY + inverse[2] * rhsT
      let moveY = inverse[1] * rhsX + inverse[3] * rhsY + inverse[4] * rhsT
      angle += inverse[2] * rhsX + inverse[4] * rhsY + inverse[5] * rhsT
      centerX += cosine * moveX - aspect * sine * moveY
      centerY += sine * moveX / aspect + cosine * moveY
      if v8Hypot(centerX - x, centerY - y) > Double(Constants.seedSearch) { return nil }
    }
    return nil
  }
}

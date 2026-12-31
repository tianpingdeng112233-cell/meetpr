import Foundation
import Testing

@testable import BarPath

struct V8MathTests {
  @Test func measureChecksFullCircleAtSubpixelBoundary() async {
    let source = GraySource(width: 16, height: 16, times: [0]) { _ in
      var pixels = [UInt8](repeating: 0, count: 16 * 16)
      pixels[8 * 16 + 8] = 2
      pixels[8 * 16 + 9] = 2
      return pixels
    }
    let circle = PlateCircle(time: 0, x: 0.51171875, y: 0.509765625, radius: 0.20275439389825517)
    let request = MeasurementRequest(
      startSeconds: 0, endSeconds: 1, circle: circle, diameterM: 0.45, lift: "squat")
    // In V8 the mask extends one ULP beyond the hand-drawn circle.
    await #expect(throws: MeasurementError.noTexture) {
      try await BarPath.measure(source, request)
    }
  }

  @Test func hypotMatchesNodeBits() {
    // Node v25.9.0, Math.hypot(x, y).toPrecision(17). Random pairs use seed 145.
    let cases: [((Double, Double), Double)] = [
      ((6.0 / 32, 5.0 / 32), 0.24407030237208299),
      ((3, 3), 4.2426406871192857),
      ((-265.90326428413391, -88.815542757511139), 280.34397905478414),
      ((-509.14144098758698, -594.89285796880722), 783.02140417309920),
      ((-612.24352359771729, -588.94948512315750), 849.53141684941875),
      ((440.44238150119781, -22.764713466167450), 441.03029782730738),
      ((-292.51526713371277, 527.14126199483871), 602.86241515275981),
      ((111.28896415233612, -594.77732747793198), 605.09941565323879),
      ((-308.85319948196411, 510.29928892850876), 596.48609632680257),
      ((-493.92926871776581, -513.84543389081955), 712.74346887678428),
      ((1e308, 1e308), 1.4142135623730951e308),
      ((1e-300, -1e-300), 1.4142135623730952e-300),
      ((.leastNonzeroMagnitude, .leastNonzeroMagnitude), .leastNonzeroMagnitude),
      ((-0.0, 0), 0), ((-7, -0.0), 7),
      ((-.infinity, .nan), .infinity), ((.nan, .infinity), .infinity),
      ((.nan, -12), .nan), ((13, .nan), .nan), ((.nan, .nan), .nan),
    ]
    for ((x, y), expected) in cases {
      #expect(v8Hypot(x, y).bitPattern == expected.bitPattern, "hypot(\(x), \(y))")
    }
    let radius = 128 * 0.2983106733130747
    #expect(v8Hypot(3, 3) > radius / 9)
  }

  @Test func directionTablesComparedWithSystemMath() throws {
    for (count, table) in [(64, Gradient.directions), (96, Gradient.folds[0])] {
      try #require(table.count == count)
      var cosineDifferences = 0
      var sineDifferences = 0
      var directionsChanged = 0
      for (index, pair) in table.enumerated() {
        let angle = 2 * Double.pi * (Double(index) + 0.5) / Double(count)
        let cosineDiffers = pair.0.bitPattern != cos(angle).bitPattern
        let sineDiffers = pair.1.bitPattern != sin(angle).bitPattern
        if cosineDiffers { cosineDifferences += 1 }
        if sineDiffers { sineDifferences += 1 }
        if cosineDiffers || sineDiffers { directionsChanged += 1 }
      }
      print(
        "V8 vs system", count, "directions", directionsChanged,
        "cos", cosineDifferences, "sin", sineDifferences)
    }
    // Node v25.9.0, ada0db0: directions and circleTrig(96), cosine then sine per angle.
    #expect(directionChecksum(Gradient.directions) == 0xed77_951d_8939_6652)
    #expect(directionChecksum(Gradient.folds[0]) == 0x96fc_d168_9459_31f2)
  }

  // FNV-1a over the little-endian bytes of each Double, independent of host byte order.
  private func directionChecksum(_ table: [(Double, Double)]) -> UInt64 {
    var checksum: UInt64 = 0xcbf2_9ce4_8422_2325
    for (cosine, sine) in table {
      for component in [cosine, sine] {
        withUnsafeBytes(of: component.bitPattern.littleEndian) { bytes in
          for byte in bytes {
            checksum = (checksum ^ UInt64(byte)) &* 0x100_0000_01b3
          }
        }
      }
    }
    return checksum
  }
}

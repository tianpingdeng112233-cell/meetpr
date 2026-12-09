import Foundation

enum VideoUploadTier {
  static let sampleInterval: TimeInterval = 15

  static func shouldSwitch(sent: Int64, elapsed: TimeInterval, remaining: Int64) -> Bool {
    (sampleInterval...(2 * sampleInterval)).contains(elapsed) && sent > 0
      && Double(remaining) * elapsed > Double(sent) * 120
  }

  static func startsLow(lastWeak: Date?, now: Date) -> Bool {
    guard let lastWeak else { return false }
    return (0..<600).contains(now.timeIntervalSince(lastWeak))
  }
}

struct LowVideoRendition {
  let frameRate: Int32 = 30
  let audioChannels = 1
  let audioRate = 64_000

  func videoRate(source: Float) -> Int {
    guard source.isFinite, source > 0 else { return 1_200_000 }
    return max(1, Int(min(source, 1_200_000)))
  }

  func requiresFrameConversion(source: Float) -> Bool { source > Float(frameRate) }
}

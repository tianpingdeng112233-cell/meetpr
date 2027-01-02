import Foundation

public struct BarMeasurement: Codable, Sendable {
  public let engineVersion, metricVersion: String
  public let sameVideoOnly: Bool
  public let reps: [Repetition]
  public let count: RepCount
  public let frames: [MotionFrame]
  public let doubts: [String]
  public let requiresReview: Bool
  public let velocityLossPct: Double?
  public let velocityLossSupport: String?
  public let velocityLossPctThreshold: Double?
  public let diagnostics: Diagnostics
}

public struct RepCount: Codable, Sendable {
  public let detected: Int
  public let expected: Int?
  public let used: Int
  public let matches, constrained: Bool
}

public struct Repetition: Codable, Sendable {
  public let start, bottom, top, end, mean, travelCM: Double
  public let meanThreshold, thresholdStart, thresholdEnd: Double?
  public let confidence: String
  public let confidenceScore: Double
  public let confidenceReasons: [String]
  public let order: String
  public let concentricAdjustment: ConcentricAdjustment?
  public let lockoutTailTrimmed: Bool?
  public let lockoutTailSeconds: Double?
  public let doubts: [String]
}

public struct MotionFrame: Codable, Sendable {
  public let time: Double
  public let valid: Bool
  public let x, y, velocity: Double?
}

public struct Scale: Codable, Sendable {
  public let userRadiusPx, usedRadiusPx: Double
  public let policy: String
  public let rimRadiusPx, rimSpread: Double?
  public let rimSupportFrames: Int
}

public struct Seed: Codable, Sendable {
  public let inputX, inputY, inputRadius, usedX, usedY, usedRadius: Double
  public let snapped: Bool
  public let shiftRatio, radiusRatio: Double
}

public struct LockoutTail: Codable, Sendable {
  public let index: Int
  public let seconds: Double
}

public struct Diagnostics: Codable, Sendable {
  public let faceMotionPairs, unobservedIntervals: Int
  public let inputSamples, timedSamples, usableTimingSamples, timingInvalidFrames: Int
  public let timingErrors: [TimingError]
  public let validSamples, usedSamples, droppedFrames: Int
  public let dropRate: Double
  public let trackingGapFrames: Int
  public let dtMedian, dtP05, dtP95, nominalFps: Double
  public let isVFR: Bool
  public let sigmaY, sigmaV, vOn, vOff: Double
  public let sgWindowSeconds, sgNEquivalent: Double
  public let sgPolyOrder: Int
  public let sgNoiseGain, qMin, metersPerPixel, deltaM: Double
  public let repOrder: String
  public let concentricAdjustments: [ConcentricAdjustment]
  public let lockoutTails: [LockoutTail]
  public let rejectedCandidates: [Rejection]
  public let scale: Scale
  public let seedTime: Double
  public let lift: String
  public let seed: Seed
  public let orderConflict: Bool
}

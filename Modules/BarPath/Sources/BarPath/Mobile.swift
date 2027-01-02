import Foundation

public struct MobileFrame: Codable, Sendable {
  public let time: Double
  public let valid: Bool
  public let x, y, velocity: Double
}
public struct IOSMeasurement: Codable, Sendable {
  public let engineVersion, metricVersion: String
  public let sameVideoOnly: Bool
  public let requiresReview: Bool
  public let frames: [MobileFrame]
  public let count: RepCount
  public let scale: Scale
  public let velocityLossPctThreshold: Double?
  public let reps: [IOSRep]
  public let doubts: [String]
}

public struct IOSRep: Codable, Sendable {
  public let start, bottom, top, end: Double
  public let meanThreshold, thresholdStart, thresholdEnd: Double?
  public let confidence: String
  public let confidenceScore: Double
  public let confidenceReasons: [String]
  public let concentricAdjustment: ConcentricAdjustment?
  public let mean, travelCM: Double
  public let doubts: [String]
}
public struct AndroidMeasurement: Codable, Sendable {
  public let engineVersion, metricVersion: String
  public let sameVideoOnly: Bool
  public let requiresReview: Bool
  public let frames: [MobileFrame]
  public let count: RepCount
  public let scale: Scale
  public let velocityLossPctThreshold: Double?
  public let reps: [AndroidRep]
  public let reason: String?
}

public struct AndroidRep: Codable, Sendable {
  public let start, bottom, top, end: Double
  public let meanThreshold, thresholdStart, thresholdEnd: Double?
  public let confidence: String
  public let confidenceScore: Double
  public let confidenceReasons: [String]
  public let concentricAdjustment: ConcentricAdjustment?
  public let meanSpeed, travelCm: Double
  public let reason: String?
}

extension BarMeasurement {
  /// mobileFrames
  private func mobileFrames() -> [MobileFrame] {
    frames.map { frame in
      guard frame.valid, let speed = frame.velocity, speed.isFinite, let x = frame.x,
        let y = frame.y
      else {
        return MobileFrame(time: frame.time, valid: false, x: 0, y: 0, velocity: 0)
      }
      return MobileFrame(time: frame.time, valid: true, x: x, y: y, velocity: speed)
    }
  }

  /// toAndroid.reason
  private func reason(_ list: [String]) -> String? {
    switch list.first {
    case "oblique": return "angle"
    case "unstable": return "shake"
    default: return list.first
    }
  }

  /// toIOS / mobileRep
  public func toIOS() -> IOSMeasurement {
    IOSMeasurement(
      engineVersion: engineVersion, metricVersion: metricVersion, sameVideoOnly: true,
      requiresReview: requiresReview, frames: mobileFrames(), count: count,
      scale: diagnostics.scale,
      velocityLossPctThreshold: velocityLossPctThreshold,
      reps: reps.map { rep in
        IOSRep(
          start: rep.start, bottom: rep.bottom, top: rep.top, end: rep.end,
          meanThreshold: rep.meanThreshold, thresholdStart: rep.thresholdStart,
          thresholdEnd: rep.thresholdEnd,
          confidence: rep.confidence, confidenceScore: rep.confidenceScore,
          confidenceReasons: rep.confidenceReasons,
          concentricAdjustment: rep.concentricAdjustment,
          mean: rep.mean, travelCM: rep.travelCM, doubts: rep.doubts)
      }, doubts: doubts)
  }
  /// toAndroid / mobileRep
  public func toAndroid() -> AndroidMeasurement {
    AndroidMeasurement(
      engineVersion: engineVersion, metricVersion: metricVersion, sameVideoOnly: true,
      requiresReview: requiresReview, frames: mobileFrames(), count: count,
      scale: diagnostics.scale,
      velocityLossPctThreshold: velocityLossPctThreshold,
      reps: reps.map { rep in
        AndroidRep(
          start: rep.start, bottom: rep.bottom, top: rep.top, end: rep.end,
          meanThreshold: rep.meanThreshold, thresholdStart: rep.thresholdStart,
          thresholdEnd: rep.thresholdEnd,
          confidence: rep.confidence, confidenceScore: rep.confidenceScore,
          confidenceReasons: rep.confidenceReasons,
          concentricAdjustment: rep.concentricAdjustment,
          meanSpeed: rep.mean, travelCm: rep.travelCM, reason: reason(rep.doubts))
      }, reason: reason(doubts))
  }
}

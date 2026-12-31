import Foundation
import Testing

@testable import BarPath

extension GoldenTests {
  // Force branches that are absent in some (or all) successful synthetic measurements.
  @Test func projectionPlaceholdersAndReasons() throws {
    let fixture = try Fixture(#require(Fixture.all().first { $0.lastPathComponent == "squat" }))
    var fields = fixture.expected
    var reps = try #require(fields["reps"] as? [Object])
    var frames = try #require(fields["frames"] as? [Object])
    frames[0]["valid"] = false
    frames[1]["velocity"] = NSNull()
    fields["frames"] = frames
    reps[0]["meanThreshold"] = NSNull()
    reps[0]["thresholdStart"] = NSNull()
    reps[0]["thresholdEnd"] = NSNull()
    for (reasons, expected) in [
      (["oblique", "unstable"], "angle"), (["unstable", "oblique"], "shake"),
      (["dark", "unstable"], "dark"),
    ] {
      fields["doubts"] = reasons
      reps[0]["doubts"] = reasons
      fields["reps"] = reps
      let data = try JSONSerialization.data(withJSONObject: fields)
      let report = try JSONDecoder().decode(BarMeasurement.self, from: data)
      verifyProjections(report)
      let android = report.toAndroid()
      #expect(android.reason == expected)
      #expect(android.reps.first?.reason == expected)
    }
  }
}

private func checkFrames(_ frames: [MobileFrame], against originals: [MotionFrame]) {
  #expect(frames.count == originals.count)
  for (frame, original) in zip(frames, originals) {
    #expect(frame.time == original.time)
    if original.valid, let speed = original.velocity, speed.isFinite {
      #expect(frame.valid)
      #expect(frame.x == original.x && frame.y == original.y)
      #expect(frame.velocity == speed)
    } else {
      #expect(!frame.valid)
      #expect(frame.x == 0 && frame.y == 0 && frame.velocity == 0)
    }
  }
}

private func checkCount(_ count: RepCount, against original: RepCount) {
  #expect(count.detected == original.detected)
  #expect(count.expected == original.expected)
  #expect(count.used == original.used)
  #expect(count.matches == original.matches)
  #expect(count.constrained == original.constrained)
}

private func checkScale(_ scale: Scale, against original: Scale) {
  #expect(scale.userRadiusPx == original.userRadiusPx)
  #expect(scale.usedRadiusPx == original.usedRadiusPx)
  #expect(scale.policy == original.policy)
  #expect(scale.rimRadiusPx == original.rimRadiusPx)
  #expect(scale.rimSpread == original.rimSpread)
  #expect(scale.rimSupportFrames == original.rimSupportFrames)
}

private func checkAdjustment(
  _ adjustment: ConcentricAdjustment?, against original: ConcentricAdjustment?
) {
  #expect(adjustment?.index == original?.index)
  #expect(adjustment?.startSeconds == original?.startSeconds)
  #expect(adjustment?.endSeconds == original?.endSeconds)
  #expect(adjustment?.startCM == original?.startCM)
  #expect(adjustment?.endCM == original?.endCM)
}

func verifyProjections(_ report: BarMeasurement) {
  checkIOS(report.toIOS(), against: report)
  checkAndroid(report.toAndroid(), against: report)
}

private func checkIOS(_ ios: IOSMeasurement, against report: BarMeasurement) {
  #expect(ios.engineVersion == report.engineVersion)
  #expect(ios.metricVersion == report.metricVersion)
  #expect(ios.sameVideoOnly)
  #expect(ios.requiresReview == report.requiresReview)
  checkCount(ios.count, against: report.count)
  checkScale(ios.scale, against: report.diagnostics.scale)
  checkFrames(ios.frames, against: report.frames)
  #expect(ios.reps.count == report.count.used && ios.reps.count == report.reps.count)
  #expect(ios.velocityLossPctThreshold == report.velocityLossPctThreshold)
  #expect(ios.doubts == report.doubts)
  for (rep, original) in zip(ios.reps, report.reps) {
    #expect(rep.start == original.start)
    #expect(rep.bottom == original.bottom)
    #expect(rep.top == original.top)
    #expect(rep.end == original.end)
    checkAdjustment(rep.concentricAdjustment, against: original.concentricAdjustment)
    #expect(rep.mean == original.mean && rep.travelCM == original.travelCM)
    #expect(rep.meanThreshold == original.meanThreshold)
    #expect(rep.thresholdStart == original.thresholdStart)
    #expect(rep.thresholdEnd == original.thresholdEnd)
    #expect(rep.confidence == original.confidence)
    #expect(rep.confidenceScore == original.confidenceScore)
    #expect(rep.confidenceReasons == original.confidenceReasons)
    #expect(rep.doubts == original.doubts)
  }
}

private func checkAndroid(_ android: AndroidMeasurement, against report: BarMeasurement) {
  #expect(android.engineVersion == report.engineVersion)
  #expect(android.metricVersion == report.metricVersion)
  #expect(android.sameVideoOnly)
  #expect(android.requiresReview == report.requiresReview)
  checkCount(android.count, against: report.count)
  checkScale(android.scale, against: report.diagnostics.scale)
  checkFrames(android.frames, against: report.frames)
  #expect(android.reps.count == report.count.used && android.reps.count == report.reps.count)
  #expect(android.velocityLossPctThreshold == report.velocityLossPctThreshold)
  #expect(android.reason == androidReason(report.doubts))
  for (rep, original) in zip(android.reps, report.reps) {
    #expect(rep.start == original.start)
    #expect(rep.bottom == original.bottom)
    #expect(rep.top == original.top)
    #expect(rep.end == original.end)
    checkAdjustment(rep.concentricAdjustment, against: original.concentricAdjustment)
    #expect(rep.meanSpeed == original.mean && rep.travelCm == original.travelCM)
    #expect(rep.meanThreshold == original.meanThreshold)
    #expect(rep.thresholdStart == original.thresholdStart)
    #expect(rep.thresholdEnd == original.thresholdEnd)
    #expect(rep.confidence == original.confidence)
    #expect(rep.confidenceScore == original.confidenceScore)
    #expect(rep.confidenceReasons == original.confidenceReasons)
    #expect(rep.reason == androidReason(original.doubts))
  }
}

private func androidReason(_ doubts: [String]) -> String? {
  let names = ["oblique": "angle", "unstable": "shake"]
  return doubts.first.map { names[$0] ?? $0 }
}

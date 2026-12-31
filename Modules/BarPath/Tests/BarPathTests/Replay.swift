import Foundation
import Testing

@testable import BarPath

// vbt-engine.js replayAnalysis. Decode only tracking inputs, never scale, seed or reps.
struct Replay: Decodable {
  var samples: [Sample]
  var gamma: [Double]
  var dark, partialCircle: [Int]
  var offAxisDeg: Double?
  var trackLost, compressed, cameraUnstable: Bool

  func track(for plan: MeasurementPlan) throws -> Track {
    let count = plan.times.count
    try #require(samples.count == count && gamma.count == count)
    try #require(dark.count == count && partialCircle.count == count)
    var aligned = samples
    for index in aligned.indices {
      aligned[index].time = plan.times[index]
      aligned[index].gamma = gamma[index]
      aligned[index].partial = partialCircle[index] == 1
    }
    return Track(
      samples: aligned, dark: dark.map { $0 == 1 }, trackLost: trackLost,
      offAxisDeg: offAxisDeg, compressed: compressed, cameraUnstable: cameraUnstable)
  }
}

extension Fixture {
  func replayAnalysis() throws -> BarMeasurement {
    if let code = stages["trackingError"] as? String {
      throw try #require(MeasurementError(rawValue: code))
    }
    let plan = try BarPath.prepare(meta, request)
    let replay = try JSONDecoder().decode(Replay.self, from: stageData)
    return try BarPath.analyze(plan, replay.track(for: plan))
  }
}

extension GoldenTests {
  @Test func analysis() throws {
    for url in try Fixture.all() {
      let fixture = try Fixture(url)
      do {
        try fixture.verify(fixture.replayAnalysis(), stage: "analysis")
      } catch let error as MeasurementError {
        try fixture.verifyResult(["error": ["code": error.rawValue]], stage: "analysis")
      }
    }
  }

  // All synthetic movies have clear shooting flags. Exercise the other values in memory.
  @Test func replayShootingFlags() throws {
    let url = try #require(Fixture.all().first { $0.lastPathComponent == "squat" })
    let fixture = try Fixture(url)
    let plan = try BarPath.prepare(fixture.meta, fixture.request)
    var replay = try JSONDecoder().decode(Replay.self, from: fixture.stageData)
    replay.compressed = true
    replay.cameraUnstable = true
    replay.offAxisDeg = 31
    replay.dark = Array(repeating: 1, count: replay.samples.count)
    replay.partialCircle = replay.dark
    replay.gamma = Array(repeating: 0.2, count: replay.samples.count)
    let result = try BarPath.analyze(plan, replay.track(for: plan))
    #expect(result.doubts == ["compressed", "unstable", "oblique"])
    #expect(result.diagnostics.qMin == 0.2)
    let rep = try #require(result.reps.first)
    #expect(rep.doubts == ["outOfFrame", "dark"])
    #expect(rep.confidenceReasons.contains("SHOOTING"))
    replay.trackLost = true
    #expect(throws: MeasurementError.trackLost) {
      try BarPath.analyze(plan, replay.track(for: plan))
    }
  }
}

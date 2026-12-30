import CoreModels
import Foundation
import Observation

/// Times in the request refer to the original. Result times start at the trim's leading edge.
/// Positions are normalized to the oriented picture. Radius is a fraction of its width.
struct PlateCircle: Codable, Equatable, Sendable {
  var time: Double
  var x: Double
  var y: Double
  var radius: Double
}

struct BarSpeedRequest: Sendable {
  let original: URL
  let trim: ClosedRange<Double>
  let circle: PlateCircle
  let diameterMeters: Double
  let expectedReps: Int?
  let family: LiftFamily
}

struct BarSpeedResult: Codable, Equatable, Sendable {
  enum Doubt: String, Codable, Sendable {
    case outOfFrame, oblique, unstable, dark, compressed
  }

  struct Rep: Codable, Equatable, Sendable {
    var start: Double
    var bottom: Double
    var top: Double
    var end: Double
    let mean: Double
    let travelCM: Double
    var doubts: [Doubt]
  }

  struct Frame: Codable, Equatable, Sendable {
    var time: Double
    let x: Double
    let y: Double
    let valid: Bool
    let velocity: Double
  }

  var reps: [Rep]
  var frames: [Frame]
  var doubts: [Doubt]
  let engineVersion: String
  let metricVersion: String
}

protocol BarSpeedEngine: Sendable {
  func suggest(original: URL) async throws -> PlateCircle
  func analyze(
    _ request: BarSpeedRequest, progress: @MainActor @Sendable (Double) -> Void
  ) async throws -> BarSpeedResult
}

/// Numeric sample only. Never inspect, upload or bundle a student's movie.
struct SampleBarSpeedEngine: BarSpeedEngine {
  enum Scenario: CaseIterable, Sendable {
    case normal, partial, compressed, cancelled, failure
  }

  var scenario = Scenario.normal
  var step = Duration.milliseconds(130)

  func suggest(original: URL) async throws -> PlateCircle {
    // Like BarSpeedSample, express the crop in the full take's coordinates
    // (82% scale, inset by 9% horizontally and 13.6% vertically).
    PlateCircle(time: 3, x: 0.402, y: 0.403, radius: 0.126)
  }

  func analyze(
    _ request: BarSpeedRequest, progress: @MainActor @Sendable (Double) -> Void
  ) async throws -> BarSpeedResult {
    for tick in 1...50 {
      try await Task.sleep(for: step)
      try Task.checkCancellation()
      await progress(Double(tick) / 50)
    }
    if scenario == .cancelled { throw CancellationError() }
    guard scenario != .failure,
      let url = Bundle.module.url(forResource: "BarSpeedSample", withExtension: "json")
    else { throw CocoaError(.fileReadUnknown) }
    var result = try JSONDecoder().decode(BarSpeedResult.self, from: Data(contentsOf: url))
    result.reps = Array(result.reps.prefix(max(1, request.expectedReps ?? result.reps.count)))
    if scenario == .partial {
      for index in result.reps.indices.suffix(2) { result.reps[index].doubts = [.outOfFrame] }
    }
    if scenario == .compressed { result.doubts = [.compressed] }
    // The 21.6 s prototype clip starts at 2.5 s in the original. Keep that offset
    // when the student selects the full take, and fit the sample to shorter selections.
    let duration = request.trim.upperBound - request.trim.lowerBound
    let offset = max(0, min(2.5 - request.trim.lowerBound, duration - 21.6))
    let factor = min(1, duration / 21.6)
    func local(_ time: Double) -> Double { offset + time * factor }
    for index in result.reps.indices {
      var rep = result.reps[index]
      rep.start = local(rep.start)
      rep.bottom = local(rep.bottom)
      rep.top = local(rep.top)
      rep.end = local(rep.end)
      result.reps[index] = rep
    }
    for index in result.frames.indices {
      result.frames[index].time = local(result.frames[index].time)
    }
    return result
  }
}

@MainActor @Observable
final class BarSpeedAnalysis {
  enum Phase { case selecting, analyzing, replay, failure }
  private(set) var phase = Phase.selecting
  private(set) var progress = 0.0
  private(set) var result: BarSpeedResult?
  let engine: any BarSpeedEngine

  init(engine: any BarSpeedEngine = SampleBarSpeedEngine()) {
    self.engine = engine
  }

  func analyze(_ request: BarSpeedRequest) async {
    phase = .analyzing
    progress = 0
    result = nil
    do {
      let output = try await engine.analyze(request) { self.progress = $0 }
      try Task.checkCancellation()
      result = output
      phase = .replay
    } catch is CancellationError {
      phase = .selecting
    } catch {
      phase = .failure
    }
  }
}

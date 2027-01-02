import Foundation

public enum MeasurementError: String, Error, Sendable {
  case badSource = "BAD_SOURCE"
  case badTrim = "BAD_TRIM"
  case emptyTrim = "EMPTY_TRIM"
  case badFrame = "BAD_FRAME"
  case badCircle = "BAD_CIRCLE"
  case badDiameter = "BAD_DIAMETER"
  case badLift = "BAD_LIFT"
  case badCount = "BAD_COUNT"
  case seedTimeGap = "SEED_TIME_GAP"
  case noTexture = "NO_TEXTURE"
  case trackLost = "TRACK_LOST"
  case noReps = "NO_REPS"
}

/// A cancelled measurement must never surface as a shooting or analysis failure.
func rejectMeasurement(_ error: MeasurementError) throws -> Never {
  try Task.checkCancellation()
  throw error
}

public struct GraySource: Sendable {
  public let width, height: Int
  public let times: [Double]
  public var compressed, cameraUnstable: Bool
  let frame: @Sendable (Int) async throws -> [UInt8]

  /// vbt-engine.js source.frame(i), original presentation order, tightly packed rows.
  public init(
    width: Int, height: Int, times: [Double], compressed: Bool = false,
    cameraUnstable: Bool = false, frame: @escaping @Sendable (Int) async throws -> [UInt8]
  ) {
    self.width = width
    self.height = height
    self.times = times
    self.compressed = compressed
    self.cameraUnstable = cameraUnstable
    self.frame = frame
  }

  var metadata: FrameMetadata {
    FrameMetadata(width: width, height: height, times: times)
  }

  /// frameAt / checkFrame
  func frameAt(_ index: Int) async throws -> [UInt8] {
    try Task.checkCancellation()
    let gray = try await frame(index)
    try Task.checkCancellation()
    guard gray.count == width * height else { try rejectMeasurement(.badFrame) }
    return gray
  }
}

struct FrameMetadata: Decodable, Sendable {
  let width, height: Int
  let times: [Double]

  /// timeline
  func timeline(_ start: Double, _ end: Double) throws -> Timeline {
    guard width >= 8, height >= 8, width <= Int.max / height, !times.isEmpty else {
      try rejectMeasurement(.badSource)
    }
    guard start.isFinite, end.isFinite, start >= 0, start < end else {
      try rejectMeasurement(.badTrim)
    }
    var clock = Timeline()
    var last = -Double.infinity
    for (index, time) in times.enumerated() {
      if index.isMultiple(of: 1024) { try Task.checkCancellation() }
      if !time.isFinite {
        clock.errors.append(.init(index: index, reason: "NON_FINITE_PTS"))
        continue
      }
      if time < start || time > end { continue }
      if time - last <= 1e-4 {
        clock.errors.append(.init(index: index, reason: "NON_MONOTONIC_PTS"))
        continue
      }
      clock.indices.append(index)
      last = time
    }
    guard !clock.indices.isEmpty else { try rejectMeasurement(.emptyTrim) }
    return clock
  }
}

public struct TimingError: Codable, Sendable {
  public let index: Int
  public let reason: String
}

struct Timeline {
  var indices: [Int] = []
  var errors: [TimingError] = []
}

public struct PlateCircle: Codable, Sendable {
  public var time, x, y, radius: Double
  /// calibration: x and radius relative to width, y relative to height.
  public init(time: Double, x: Double, y: Double, radius: Double) {
    self.time = time
    self.x = x
    self.y = y
    self.radius = radius
  }
}

public struct MeasurementRequest: Codable, Sendable {
  public var startSeconds, endSeconds, diameterM: Double
  public var circle: PlateCircle?
  public var expectedReps: Int?
  public var lift: String
  /// measure request
  public init(
    startSeconds: Double, endSeconds: Double, circle: PlateCircle?, diameterM: Double,
    expectedReps: Int? = nil, lift: String
  ) {
    self.startSeconds = startSeconds
    self.endSeconds = endSeconds
    self.circle = circle
    self.diameterM = diameterM
    self.expectedReps = expectedReps
    self.lift = lift
  }

  /// calibration / calibrate: measure overrides diameterPx with twice the requested radius.
  func calibration(_ source: FrameMetadata) throws -> Calibration {
    guard let circle, (0...1).contains(circle.x), (0...1).contains(circle.y),
      (startSeconds...endSeconds).contains(circle.time),
      circle.radius > 0, circle.radius <= 0.5
    else { try rejectMeasurement(.badCircle) }
    guard (0.15...0.50).contains(diameterM) else { try rejectMeasurement(.badDiameter) }
    let x = circle.x * Double(source.width)
    let y = circle.y * Double(source.height)
    let radius = circle.radius * Double(source.width)
    guard radius > 3, y >= radius, y + radius <= Double(source.height) else {
      try rejectMeasurement(.badCircle)
    }
    guard ["squat", "bench", "deadlift"].contains(lift) else { try rejectMeasurement(.badLift) }
    if let expectedReps, expectedReps <= 0 { try rejectMeasurement(.badCount) }
    return Calibration(circle: circle, x: x, y: y, radius: radius)
  }
}

struct Calibration {
  let circle: PlateCircle
  let x, y, radius: Double
}

struct Sample: Decodable, Sendable {
  var time: Double
  var valid: Bool
  var x, y, radius, rimRadiusPx: Double?
  var gamma = 1.0, gammaAnchor = 1.0
  var partial = false
  enum CodingKeys: String, CodingKey {
    case time, valid, x, y, rimRadiusPx
    case radius = "r"
  }
}

struct Track {
  let samples: [Sample]
  let dark: [Bool]
  let trackLost: Bool
  let offAxisDeg: Double?
  let compressed, cameraUnstable: Bool
}

struct MeasurementPlan {
  let meta: FrameMetadata
  let request: MeasurementRequest
  let clock: Timeline
  let calibration: Calibration
  let times: [Double]
  let seed: Int
}

public enum BarPath {
  /// prepare: select the original PTS and the nearest seed, keeping the earlier tie.
  static func prepare(_ source: FrameMetadata, _ request: MeasurementRequest) throws
    -> MeasurementPlan
  {
    try Task.checkCancellation()
    let clock = try source.timeline(request.startSeconds, request.endSeconds)
    let cal = try request.calibration(source)
    let times = clock.indices.map { source.times[$0] }
    let target = cal.circle.time
    let seed = times.indices.reduce(0) {
      abs(times[$1] - target) < abs(times[$0] - target) ? $1 : $0
    }
    let intervals = diffArray(times)
    let halfGap = max(Constants.windowSeconds / 4, intervals.isEmpty ? 0 : 2 * median(intervals))
    guard abs(times[seed] - target) <= halfGap + 1e-9 else { try rejectMeasurement(.seedTimeGap) }
    return MeasurementPlan(
      meta: source, request: request, clock: clock, calibration: cal, times: times, seed: seed)
  }

  /// track: initialize both directions before reading another frame.
  static func track(
    _ source: GraySource, _ plan: MeasurementPlan,
    progress: @Sendable (Double) -> Void = { _ in }
  ) async throws -> Track {
    let clock = plan.clock
    let times = plan.times
    let seed = plan.seed
    let cal = plan.calibration
    progress(0)
    let gray = try await source.frameAt(clock.indices[seed])
    let forward = try FaceTracker(source, gray, cal, times[seed])
    let reverse = seed > 0 ? try FaceTracker(source, gray, cal, -times[seed]) : nil
    var samples = times.map { Sample(time: $0, valid: false) }
    var dark = Array(repeating: false, count: times.count)
    dark[seed] = darkFrame(gray)
    var done = 1
    var aborted = false
    // track.scan
    for (direction, tracker) in [(1, forward), (-1, reverse)] {
      guard let tracker else { continue }
      var index = seed + direction
      while times.indices.contains(index) {
        let frame = try await source.frameAt(clock.indices[index])
        dark[index] = darkFrame(frame)
        try tracker.step(frame, Double(direction) * times[index])
        done += 1
        if done % 16 == 0 {
          progress(Double(done) / Double(times.count + 1))
          await Task.yield()
        }
        index += direction
      }
      let result = try tracker.finish()
      aborted = aborted || result.aborted
      for (offset, sample) in result.frames.enumerated() where offset > 0 || direction == 1 {
        if offset.isMultiple(of: 1024) { try Task.checkCancellation() }
        let position = seed + direction * offset
        samples[position] = sample
        samples[position].time = times[position]
      }
    }
    try Task.checkCancellation()
    return Track(
      samples: samples, dark: dark, trackLost: aborted, offAxisDeg: forward.offAxisDeg,
      compressed: source.compressed, cameraUnstable: source.cameraUnstable)
  }

  /// darkFrame
  static func darkFrame(_ gray: [UInt8]) -> Bool {
    var bright = 0
    var count = 0
    for index in stride(from: 0, to: gray.count, by: max(1, gray.count / 512)) {
      if gray[index] >= 64 { bright += 1 }
      count += 1
    }
    return Double(bright) < Double(count) * 0.05
  }
}

/// V8 Math.hypot(x, y). Rounding can change a circle boundary by one ULP.
func v8Hypot(_ x: Double, _ y: Double) -> Double {
  if x.isInfinite || y.isInfinite { return .infinity }
  if x.isNaN || y.isNaN { return .nan }
  let scale = max(abs(x), abs(y))
  guard scale > 0 else { return 0 }
  let scaledX = abs(x) / scale
  let scaledY = abs(y) / scale
  // The first term adds exactly to zero. Kahan's second correction has no third term to adjust.
  return (scaledX * scaledX + scaledY * scaledY).squareRoot() * scale
}

/// Math.round (including negative half-integers)
func roundedPixel(_ value: Double) -> Int {
  let lower = floor(value)
  return Int(lower) + (value - lower >= 0.5 ? 1 : 0)
}

/// clamp
func clamp<Value: Comparable>(_ value: Value, _ low: Value, _ high: Value) -> Value {
  value < low ? low : (value > high ? high : value)
}

/// median / sortedCopy
func median(_ values: [Double]) -> Double {
  guard !values.isEmpty else { return .nan }
  let sorted = values.sorted()
  let middle = values.count / 2
  return values.count % 2 == 1 ? sorted[middle] : 0.5 * (sorted[middle - 1] + sorted[middle])
}

/// diffArray
func diffArray(_ values: [Double]) -> [Double] {
  zip(values.dropFirst(), values).map(-)
}

extension BarPath {
  /// measure. Times in the measurement are relative to the trim start, seedTime remains absolute.
  public static func measure(
    _ source: GraySource, _ request: MeasurementRequest,
    progress: @Sendable (Double) -> Void = { _ in }
  ) async throws -> BarMeasurement {
    let plan = try prepare(source.metadata, request)
    let tracked = try await track(source, plan, progress: progress)
    let report = try analyze(plan, tracked)
    try Task.checkCancellation()
    progress(1)
    try Task.checkCancellation()
    return report
  }
}

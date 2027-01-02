import Foundation
import Testing

@testable import BarPath

typealias Object = [String: Any]

struct Mismatch: Error, CustomStringConvertible {
  let description: String
  init(_ message: String) { description = message }
}

struct Fixture {
  let name: String
  let url: URL
  let meta: FrameMetadata
  let request: MeasurementRequest
  let stageData: Data
  let stages: Object
  let expected: Object

  static func all() throws -> [URL] {
    let root = try #require(Bundle.module.url(forResource: "synthetic", withExtension: nil))
    return try FileManager.default.contentsOfDirectory(
      at: root, includingPropertiesForKeys: nil,
      options: .skipsHiddenFiles
    ).sorted { $0.path < $1.path }
  }

  init(_ url: URL) throws {
    self.url = url
    name = url.lastPathComponent
    let decoder = JSONDecoder()
    let metadata = try Data(contentsOf: url.appending(path: "meta.json"))
    meta = try decoder.decode(FrameMetadata.self, from: metadata)
    let count = try #require(
      (JSONSerialization.jsonObject(with: metadata) as? Object)?["count"] as? Int)
    try #require(count == meta.times.count)
    request = try decoder.decode(
      MeasurementRequest.self, from: Data(contentsOf: url.appending(path: "request.json")))
    stageData = try Data(contentsOf: url.appending(path: "stages.json"))
    stages = try #require(JSONSerialization.jsonObject(with: stageData) as? Object)
    let result = try Data(contentsOf: url.appending(path: "expected.json"))
    expected = try #require(JSONSerialization.jsonObject(with: result) as? Object)
  }

  func source() throws -> GraySource {
    let gzip = try Data(contentsOf: url.appending(path: "frames.gray.gz"))
    // All 15 resources have the fixed gzip header, no optional fields.
    try #require(gzip.starts(with: [31, 139, 8, 0]) && gzip.count > 18)
    let deflate = gzip.dropFirst(10).dropLast(8)
    let bytes = try (deflate as NSData).decompressed(using: .zlib) as Data
    let size = meta.width * meta.height
    try #require(bytes.count == size * meta.times.count)
    return GraySource(width: meta.width, height: meta.height, times: meta.times) { index in
      Array(bytes[(index * size)..<((index + 1) * size)])
    }
  }

  // export-golden.js: tolerances
  private func verifyLimits() throws {
    let limits: Object = [
      "boundarySeconds": 0.02, "meanMps": 0.005, "travelCM": 0.3,
      "velocityLossPercentagePoints": 0.5, "centerPx": 0.5, "rimRadiusPct": 0.5,
      "exact": ["count", "doubts", "confidenceReasons", "confidence", "error.code"],
    ]
    try #require((expected["tolerances"] as? NSDictionary)?.isEqual(to: limits) == true)
  }

  // export-golden.js: allowance / compare
  static func withinTolerance(_ delta: Double, limit: Double) -> Bool {
    delta == 0 || (limit > 0 && delta <= limit + 1e-12)
  }

  @discardableResult
  func compare(
    _ actual: Object, stages useStages: Bool = false, reference: Object? = nil
  ) throws
    -> [String: Double]
  {
    try verifyLimits()
    var maxima: [String: Double] = [:]
    func compareNumber(_ left: NSNumber, _ right: NSNumber, _ path: String, _ key: String) throws {
      let spec = allowance(key, path, left.doubleValue)
      let delta = abs(left.doubleValue - right.doubleValue)
      if let group = spec.group {
        maxima[group] = max(maxima[group] ?? 0, delta * spec.scale)
      }
      let matches =
        spec.group != nil
        ? Self.withinTolerance(delta, limit: spec.limit / spec.scale)
        : atFilePrecision(
          right.doubleValue, key, parent: path.contains(".samples[") ? "samples" : "")
          == left.doubleValue
      if matches { return }
      throw Mismatch("\(path) \(left) vs \(right), Δ \(delta * spec.scale) > \(spec.limit)")
    }
    func check(_ reference: Any, _ value: Any, _ path: String, _ key: String) throws {
      if let object = reference as? Object, let result = value as? Object {
        guard object.keys == result.keys else {
          throw Mismatch("\(path) keys \(Set(object.keys).symmetricDifference(result.keys))")
        }
        for (field, item) in object {
          try check(item, try #require(result[field]), path + "." + field, field)
        }
        return
      }
      if let array = reference as? [Any], let result = value as? [Any],
        array.count == result.count
      {
        for index in array.indices {
          try check(array[index], result[index], "\(path)[\(index)]", key)
        }
        return
      }
      if let left = reference as? NSNumber, let right = value as? NSNumber,
        CFGetTypeID(left) == CFGetTypeID(right)
      {
        return try compareNumber(left, right, path, key)
      }
      if reference is NSNull && value is NSNull { return }
      if let string = reference as? String, string == value as? String { return }
      throw Mismatch("\(path) type, length or value mismatch")
    }
    try check(reference ?? (useStages ? stages : expected), actual, name, "")
    return maxima
  }

  private struct Allowance {
    let group: String?
    let scale, limit: Double
    init(_ group: String?, _ scale: Double, _ limit: Double) {
      self.group = group
      self.scale = scale
      self.limit = limit
    }
  }
  // export-golden.js: allowance. Other numeric fields must match at file precision.
  private func allowance(_ key: String, _ path: String, _ value: Double)
    -> Allowance
  {
    if (key == "x" || key == "y") && (path.contains(".frames[") || path.contains(".samples[")) {
      let scale = path.contains(".frames[") ? Double(key == "x" ? meta.width : meta.height) : 1
      return Allowance(key, scale, 0.5)
    }
    if key == "rimRadiusPx" { return Allowance("rim", 1, abs(value) * 0.5 / 100) }
    if key == "velocityLossPct" || key == "velocityLossPctThreshold" {
      return Allowance("loss", 1, 0.5)
    }
    if path.contains(".reps[") {
      switch key {
      case "start", "bottom", "top", "end", "thresholdStart", "thresholdEnd",
        "startFrameTime", "endFrameTime":
        return Allowance("time", 1, 0.02)
      case "mean", "meanThreshold": return Allowance("mean", 1, 0.005)
      case "travelCM": return Allowance("travel", 1, 0.3)
      default: break
      }
    }
    return Allowance(nil, 1, 0)
  }
}

extension Fixture {
  // export-golden.js precision / encode. Never round tolerance-controlled measurements.
  func atFilePrecision(_ value: Double, _ key: String, parent: String = "") -> Double {
    if key == "gamma" || key == "offAxisDeg"
      || (parent == "samples" && ["x", "y", "r", "rimRadiusPx"].contains(key))
    {
      return value
    }
    let digits: Int
    switch key {
    case "x", "y": digits = 5
    case "radius", "inputX", "inputY", "inputRadius", "usedX", "usedY", "usedRadius":
      digits = 5
    case "r", "aspect": digits = 3
    case "time", "times", "seconds", "start", "bottom", "top", "end", "thresholdStart",
      "thresholdEnd", "at", "d", "velocity", "mean", "meanThreshold", "meanMps", "vOn",
      "vOff", "sigmaV", "diameterM":
      digits = 4
    case "shiftRatio", "radiusRatio", "rimSpread", "dropRate", "nominalFps", "sigmaY",
      "sgNoiseGain", "qMin", "metersPerPixel", "deltaM", "amp", "asym", "ROM", "confidenceScore":
      digits = 8
    default:
      if key.hasSuffix("Px") {
        digits = 3
      } else if key.hasSuffix("CM") || key.contains("Pct") || key.contains("PercentagePoints") {
        digits = 2
      } else if key.hasSuffix("Seconds") || key.hasSuffix("Time") || key.hasPrefix("dt") {
        digits = 4
      } else {
        digits = 0
      }
    }
    return fixed(value, digits: digits)
  }

  // toFixed compares the exact binary input to the decimal midpoint. Fused multiply-add
  // keeps the residual even when the scaled product alone rounds to a tie (2.675 * 100).
  private func fixed(_ value: Double, digits: Int) -> Double {
    let scale = pow(10.0, Double(digits))
    let scaled = abs(value) * scale
    guard scaled < 0x1p53 else { return value }
    let whole = scaled.rounded(.down)
    // At 2^52 a half-integer itself stops being representable.
    let roundUp =
      whole < 0x1p52
      ? (-(whole + 0.5)).addingProduct(abs(value), scale) >= 0
      : (-whole).addingProduct(abs(value), scale) >= 0.5
    let rounded = whole + (roundUp ? 1 : 0)
    return Double(signOf: value, magnitudeOf: rounded / scale)
  }

  func verify(_ report: BarMeasurement, stage: String) throws {
    let data = try JSONEncoder().encode(report)
    var actual = try #require(JSONSerialization.jsonObject(with: data) as? Object)
    // Swift Codable omits nil fields. Only restore mandatory nullable JS properties.
    func nullable(_ object: Object, _ fields: [String]) -> Object {
      var result = object
      for field in fields where result[field] == nil { result[field] = NSNull() }
      return result
    }
    actual = nullable(
      actual, ["velocityLossPct", "velocityLossPctThreshold", "velocityLossSupport"])
    actual["count"] = nullable(try #require(actual["count"] as? Object), ["expected"])
    actual["reps"] = try #require(actual["reps"] as? [Object]).map {
      nullable($0, ["thresholdStart", "thresholdEnd", "meanThreshold"])
    }
    var diagnostics = try #require(actual["diagnostics"] as? Object)
    diagnostics["scale"] = nullable(
      try #require(diagnostics["scale"] as? Object),
      ["rimRadiusPx", "rimSpread"])
    actual["diagnostics"] = diagnostics
    actual["frames"] = try #require(actual["frames"] as? [Object]).map {
      nullable($0, ["x", "y", "velocity"])
    }
    try verifyResult(actual, stage: stage)
  }

  func verifyResult(_ actual: Object, stage: String) throws {
    var reference = expected
    reference.removeValue(forKey: "tolerances")
    let delta = try compare(actual, reference: reference)
    print(stage, name, delta)
  }
}

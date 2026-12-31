import Foundation
import Testing

@testable import BarPath

@Suite(.serialized)
struct GoldenTests {
  @Test func fourVoteThreshold() throws {
    // H(x) + H(y) against a uniform 128. At r=8 the center bin gets
    // 0.6, 0.6, 0.6, 0.4, 0.6, 0.4, 0.4, 0.4 (4 only with Float32 writes).
    func level(_ position: Int) -> Double { position < 16 ? 0 : position < 32 ? 24 : 8 }
    let pixels = (0..<(48 * 48)).map { level($0 % 48) + level($0 / 48) }
    let image = GrayImage(width: 48, height: 48, gray: pixels)
    let found = try image.plateCandidates(pixels.map { UInt8(128 - $0) })
    #expect(found.contains { abs($0.x - 24.5) <= 1 && abs($0.y - 24.5) <= 1 })
  }

  @Test func downsampleTie() throws {
    // Five 3x3 passes around (32,32). The far corner contributes 2^-20.
    var pixels = (0..<(64 * 64)).map { 128.0 + Double($0 % 2) }
    pixels[63 * 64 + 63] += 1
    var image = GrayImage(width: 64, height: 64, gray: pixels)
    for _ in 0..<5 { image = try image.downsample2() }
    #expect(image.gray[3] == 128.5)
  }

  @Test func suggestionRoundsTiesToEven() async throws {
    // Two disks swap brightness. Only the center tap of each 3x3 kernel changes
    // (weight 4/16), so the disks downsample to 126.5 and 138. Ties-to-even
    // reaches the motion cutoff of 12. Rounding up gives 11 and no moving edges.
    let source = GraySource(width: 240, height: 400, times: [0, 1]) { frame in
      var pixels = [UInt8](repeating: 100, count: 240 * 400)
      for (index, centerY) in [50, 150].enumerated() {
        for y in -16...16 {
          for x in -16...16 where x * x + y * y <= 16 * 16 {
            pixels[2 * ((centerY + y) * 240 + 60 + x)] = index == frame ? 206 : 252
          }
        }
      }
      return pixels
    }
    let result = try await BarPath.suggestCircle(source)
    let circle = try #require(result)
    #expect(circle.time == 0)
    #expect(circle.x == 0.5 && circle.y == 0.75)
    #expect(circle.radius == 32.0 / 240)
  }

  @Test func cancellationDuringAnalysis() async throws {
    try await checkAnalysisCancellation(step: 0.01)
  }

  @Test func cancellationBeforeNoReps() async throws {
    try await checkAnalysisCancellation(step: 2)
  }

  @Test func cancellationWinsAtNoRepsExit() async {
    let worker = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      try rejectMeasurement(.noReps)
    }
    await #expect(throws: CancellationError.self) { try await worker.value }
  }

  @Test func meanToleranceIncludesBoundary() throws {
    let fixture = try Fixture(#require(Fixture.all().first { $0.lastPathComponent == "squat" }))
    let reference: Object = ["reps": [["mean": 0.3331]]]
    try fixture.compare(["reps": [["mean": 0.3381]]], reference: reference)
    #expect(throws: Mismatch.self) {
      try fixture.compare(["reps": [["mean": 0.338100000002]]], reference: reference)
    }
  }

  @Test func exportPrecision() throws {
    let fixture = try Fixture(#require(Fixture.all().first))
    #expect(fixture.atFilePrecision(2.675, "startCM") == 2.67)
    #expect(fixture.atFilePrecision(-2.675, "endCM") == -2.67)
    #expect(fixture.atFilePrecision(-1.125, "endCM") == -1.13)
    #expect(fixture.atFilePrecision(8.5, "sgNEquivalent") == 9)
    #expect(fixture.atFilePrecision(8.5.nextDown, "sgNEquivalent") == 8)
    #expect(fixture.atFilePrecision(0.015, "startCM") == 0.01)
    #expect(fixture.atFilePrecision(0.015.nextUp, "startCM") == 0.02)
    #expect(fixture.atFilePrecision(0.8125, "aspect") == 0.813)
    #expect(fixture.atFilePrecision(0.8125.nextDown, "aspect") == 0.812)
    #expect(fixture.atFilePrecision(1.23456, "x", parent: "samples") == 1.23456)
    #expect(fixture.atFilePrecision(1.23456, "x", parent: "frames") == 1.23456)
    #expect(fixture.atFilePrecision(0.00005.nextDown, "velocity") == 0)
  }

  @Test func diagnosticDifference() throws {
    let fixture = try Fixture(#require(Fixture.all().first { $0.lastPathComponent == "squat" }))
    let original: Object = ["diagnostics": ["rejectedCandidates": [["ROM": 1.0]]]]
    let changed: Object = ["diagnostics": ["rejectedCandidates": [["ROM": 2.0]]]]
    do {
      try fixture.compare(changed, reference: original)
      Issue.record("ROM difference was accepted")
    } catch let mismatch as Mismatch {
      #expect(mismatch.description.hasPrefix("squat.diagnostics.rejectedCandidates[0].ROM "))
    }
  }

  @Test func goldenComparator() throws {
    let cases = try Fixture.all()
    #expect(cases.count == 15)
    for url in cases {
      let fixture = try Fixture(url)
      _ = try fixture.source()
      try fixture.compare(fixture.expected)
      try fixture.compare(fixture.stages, stages: true)
      var changed = fixture.expected
      if var reps = changed["reps"] as? [Object] {
        reps[0]["mean"] = 123.0
        changed["reps"] = reps
      } else {
        changed["error"] = ["code": "WRONG"]
      }
      #expect(throws: Mismatch.self) { try fixture.compare(changed) }
    }
  }
}

extension GoldenTests {
  @Test func tracking() async throws {
    for url in try Fixture.all() {
      let fixture = try Fixture(url)
      let samples = try #require(fixture.stages["samples"] as? [Object])
      do {
        let plan = try BarPath.prepare(fixture.meta, fixture.request)
        let track = try await BarPath.track(fixture.source(), plan)
        let delta = try fixture.compare(
          ["samples": track.samples.map { $0.fields }], reference: ["samples": samples])
        try fixture.verifyObservations(track)
        print("track", fixture.name, delta)
        #expect(!samples.isEmpty && fixture.stages["trackingError"] == nil)
      } catch let error as MeasurementError {
        #expect(samples.isEmpty)
        #expect(fixture.stages["trackingError"] as? String == error.rawValue)
        print("track", fixture.name, error.rawValue)
      }
    }
  }
}

extension Fixture {
  func verifyObservations(_ track: Track) throws {
    // Decode the round-trip numbers directly as Double, without a decimal NSNumber bridge.
    let reference = try JSONDecoder().decode(Replay.self, from: stageData)
    let count = track.samples.count
    try #require(reference.gamma.count == count && reference.dark.count == count, "\(name)")
    try #require(reference.partialCircle.count == count && track.dark.count == count, "\(name)")
    for (index, sample) in track.samples.enumerated() {
      #expect(sample.gamma == reference.gamma[index], "\(name).gamma[\(index)]")
      #expect((track.dark[index] ? 1 : 0) == reference.dark[index], "\(name).dark[\(index)]")
      #expect(
        (sample.partial ? 1 : 0) == reference.partialCircle[index],
        "\(name).partialCircle[\(index)]")
    }
    #expect(stages["offAxisDeg"] != nil, "\(name).offAxisDeg")
    #expect(track.offAxisDeg == reference.offAxisDeg, "\(name).offAxisDeg")
    #expect(track.trackLost == reference.trackLost, "\(name).trackLost")
    #expect(track.compressed == reference.compressed, "\(name).compressed")
    #expect(track.cameraUnstable == reference.cameraUnstable, "\(name).cameraUnstable")
  }
}

extension Sample {
  var fields: Object {
    [
      "time": time, "valid": valid, "x": x as Any? ?? NSNull(), "y": y as Any? ?? NSNull(),
      "r": radius as Any? ?? NSNull(), "rimRadiusPx": rimRadiusPx as Any? ?? NSNull(),
    ]
  }
}

extension GoldenTests {
  @Test func endToEnd() async throws {
    let begin = ContinuousClock.now
    for url in try Fixture.all() {
      let fixture = try Fixture(url)
      let progress = AsyncStream<Double>.makeStream()
      do {
        let report = try await BarPath.measure(fixture.source(), fixture.request) {
          progress.continuation.yield($0)
        }
        progress.continuation.finish()
        let values = await progress.stream.reduce(into: [Double]()) { $0.append($1) }
        #expect(values.first == 0 && values.last == 1 && values == values.sorted())
        try fixture.verify(report, stage: "measure")
        verifyProjections(report)
      } catch let error as MeasurementError {
        try fixture.verifyResult(["error": ["code": error.rawValue]], stage: "measure")
      }
    }
    print("15 end-to-end", begin.duration(to: .now))
  }
}

extension GoldenTests {
  @Test func suggestion() async throws {
    for url in try Fixture.all() {
      let fixture = try Fixture(url)
      let data = try Data(contentsOf: url.appending(path: "suggestion.json"))
      let expected = try JSONDecoder().decode(CircleSuggestion?.self, from: data)
      let result = try await BarPath.suggestCircle(
        fixture.source(), startSeconds: fixture.request.startSeconds,
        endSeconds: fixture.request.endSeconds)
      guard let expected else {
        #expect(result == nil, "Unexpected suggestion for \(fixture.name)")
        print("suggest", fixture.name, "null")
        continue
      }
      let circle = try #require(result, "Missing suggestion for \(fixture.name)")
      let width = Double(fixture.meta.width)
      let height = Double(fixture.meta.height)
      let x = abs(circle.x - expected.x)
      let y = abs(circle.y - expected.y)
      let radius = abs(circle.radius - expected.radius)
      #expect(circle.aspect <= 1, "Raw aspect for \(fixture.name)")
      let aspect = fixture.atFilePrecision(circle.aspect, "aspect")
      print("suggest", fixture.name, circle.time, x * width, y * height, radius * width)
      print("aspect", fixture.name, circle.aspect, aspect, expected.aspect)
      #expect(aspect == expected.aspect, "Aspect for \(fixture.name)")
      #expect(circle.time == expected.time, "Frame for \(fixture.name)")
      #expect(Fixture.withinTolerance(x, limit: 1 / width), "x for \(fixture.name)")
      #expect(Fixture.withinTolerance(y, limit: 1 / height), "y for \(fixture.name)")
      #expect(Fixture.withinTolerance(radius, limit: 1 / width), "Radius for \(fixture.name)")
    }
  }

  @Test func cancellation() async throws {
    let cases = try Fixture.all()
    let fixture = try Fixture(#require(cases.first { $0.lastPathComponent == "squat" }))
    let source = try fixture.source()
    let request = fixture.request
    let events = AsyncStream<ContinuousClock.Instant>.makeStream()
    let task = Task {
      try await BarPath.measure(source, request) { progress in
        if progress >= 0.1 && progress < 1 {
          events.continuation.yield(.now)
          withUnsafeCurrentTask { $0?.cancel() }
        }
      }
    }
    do {
      _ = try await task.value
      Issue.record("Expected CancellationError")
    } catch is CancellationError {
      let end = ContinuousClock.now
      events.continuation.finish()
      let start = await events.stream.first { _ in true }
      let elapsed = try #require(start).duration(to: end)
      print("cancel", elapsed)
      #expect(elapsed < .milliseconds(300))
    }
  }
}

extension GoldenTests {
  // analyzeTracked → analyze → segmentReps, from the full-precision observations.
  @Test func stationaryMetrics() throws {
    let url = try #require(Fixture.all().first { $0.lastPathComponent == "squat" })
    let fixture = try Fixture(url)
    let replay = try JSONDecoder().decode(Replay.self, from: fixture.stageData)
    let plan = try BarPath.prepare(fixture.meta, fixture.request)
    let samples = try replay.track(for: plan).samples
    let result = try BarPath.analyze(samples, fixture.meta, 0, 0.30 / 60)
    let first = try #require(result.segments.reps.first)
    #expect(first.homeDwell == 0.6667)
    #expect(first.pauseDuration == 0.2999999999999998)
    #expect(first.dwellDetected == 0)
    let stick = try #require(first.stickV)
    // Independent cubic fits on nine PTS each. The minimum is the mean of slopes
    // at zero-based indices 78, 79, 80 (0.005 m/px), centered on frame 79.
    #expect(abs(stick - 0.38483417240750654) < 1e-12)
  }

  // measure: rejection paths absent from the endpoint goldens.
  @Test func rejectionCodes() async throws {
    let url = try #require(Fixture.all().first { $0.lastPathComponent == "squat" })
    let fixture = try Fixture(url)
    let source = try fixture.source()
    let request = fixture.request
    let empty = GraySource(width: source.width, height: source.height, times: []) { _ in [] }
    await #expect(throws: MeasurementError.badSource) { try await BarPath.measure(empty, request) }
    let invalid = GraySource(width: source.width, height: source.height, times: source.times) { _ in
      []
    }
    await #expect(throws: MeasurementError.badFrame) { try await BarPath.measure(invalid, request) }
    let gap = GraySource(width: source.width, height: source.height, times: [0]) { _ in [] }
    await #expect(throws: MeasurementError.seedTimeGap) { try await BarPath.measure(gap, request) }
    var badTrim = request
    badTrim.startSeconds = request.endSeconds
    await #expect(throws: MeasurementError.badTrim) { try await BarPath.measure(source, badTrim) }
    var badCircle = request
    badCircle.circle = nil
    await #expect(throws: MeasurementError.badCircle) {
      try await BarPath.measure(source, badCircle)
    }
    let missing = GraySource(
      width: source.width, height: source.height, times: source.times
    ) { index in
      if source.times[index] <= 0.3 { return try await source.frame(index) }
      return Array(repeating: 0, count: source.width * source.height)
    }
    await #expect(throws: MeasurementError.trackLost) {
      try await BarPath.measure(missing, request)
    }
  }
}

private func checkAnalysisCancellation(step: Double) async throws {
  let samples = (0..<12_000).map { index in
    Sample(
      time: Double(index) / 1000, valid: true, x: 50, y: index.isMultiple(of: 2) ? 50 : 50 + step)
  }
  let source = FrameMetadata(width: 100, height: 180, times: samples.map { $0.time })
  if step == 2 {
    // The same excursion without cancellation really does hit the pre-derivative rejection.
    #expect(throws: MeasurementError.noReps) {
      try BarPath.analyze(Array(samples.prefix(12)), source, 0, 0.005)
    }
  }
  let started = AsyncStream<Void>.makeStream()
  let worker = Task.detached {
    started.continuation.yield(())
    _ = try BarPath.analyze(samples, source, 0, 0.005)
  }
  _ = await started.stream.first { _ in true }
  try await Task.sleep(for: .milliseconds(20))
  let start = ContinuousClock.now
  worker.cancel()
  do {
    try await worker.value
    Issue.record("Analysis completed despite cancellation")
  } catch is CancellationError {
    let elapsed = start.duration(to: .now)
    print("cancel analysis", step, elapsed)
    #expect(elapsed < .milliseconds(300))
  }
}

import Foundation
import Testing

@testable import Analytics

@Test func productionBatchSeparatesV2AndRejectsUnapprovedFields() async throws {
  let recorder = RequestRecorder()
  let queue = EventQueueStore(directory: try makeTemporaryDirectory())
  let core = AnalyticsCore(queue: queue, installCrashCapture: { _, _ in nil })
  await core.configure(
    AnalyticsConfiguration(
      baseURL: try #require(URL(string: "https://example.com")),
      transport: { request, body in
        if request.url?.path == "/events/config" {
          return (Data(), try makeHTTPResponse(status: 503))
        }
        await recorder.append(request, body: body)
        return (Data(), try makeHTTPResponse(status: 204))
      }, accessTokenProvider: { nil }, mode: .live, privacyNoticeConfirmed: true,
      appVersion: "1.0", build: "50", crashDirectory: try makeTemporaryDirectory()))
  let identity = UUID()
  await core.track(
    .studentAction, props: ["action": .enumCase("message"), "body": .enumCase("redacted")])
  let events = syntheticEvents(identity)
  for event in events { await core.track(.studentAction, props: event) }
  await core.startCollection()
  let batch = try #require(await recorder.snapshot().first?.1)
  let object = try #require(try JSONSerialization.jsonObject(with: batch) as? [String: Any])
  let rows = try #require(object["events"] as? [[String: Any]])
  #expect(rows.count == 11)
  #expect(rows.allSatisfy { $0["schema_version"] as? Int == 2 })
  let body = try #require(String(data: batch, encoding: .utf8))
  #expect(!body.contains("redacted"))
  if let path = ProcessInfo.processInfo.environment["MPR_SYNTHETIC_BATCH"] {
    try batch.write(to: URL(fileURLWithPath: path), options: .atomic)
    let legacy = legacyEvents(identity)
    for row in legacy { await core.track(row.0, props: row.1) }
    await core.startCollection()
    let old = try #require(await recorder.snapshot().last?.1)
    try old.write(
      to: URL(fileURLWithPath: path.replacing(".json", with: "-legacy.json")), options: .atomic)
  }
}

private func syntheticEvents(_ identity: UUID) -> [[String: AnalyticsValue]] {
  [
    [
      "action": .enumCase("field_edit"), "field": .enumCase("weight"),
      "source": .enumCase("coach"), "direction": .enumCase("up"), "count": .int(1),
    ],
    ["action": .enumCase("completion"), "method": .enumCase("exercise"), "affected": .int(5)],
    [
      "action": .enumCase("set_result"), "method": .enumCase("single"),
      "set_id": .id(identity), "outcome": .enumCase("completed"),
    ],
    ["action": .enumCase("fill"), "direction": .enumCase("down"), "affected": .int(2)],
    ["action": .enumCase("timer"), "stage": .enumCase("start"), "start_sec": .int(240)],
    ["action": .enumCase("camera"), "stage": .enumCase("start"), "lens": .enumCase("front")],
    ["action": .enumCase("trim"), "stage": .enumCase("confirm"), "source": .enumCase("camera")],
    ["action": .enumCase("album"), "stage": .enumCase("saved")],
    ["action": .enumCase("delivery"), "stage": .enumCase("confirm"), "send_id": .id(identity)],
    [
      "action": .enumCase("feedback"), "stage": .enumCase("marker"), "kind": .enumCase("marker"),
      "entry": .enumCase("coach"), "open_id": .id(identity), "marker_id": .id(identity),
    ],
    [
      "action": .enumCase("message"), "stage": .enumCase("coverage"), "kind": .enumCase("share"),
      "coverage": .enumCase("partial"), "total": .int(5), "visible": .int(2),
    ],
  ]
}

private func legacyEvents(_ identity: UUID) -> [(AnalyticsEvent, StudentProperties)] {
  [
    (.bindCoachAction, ["stage": .enumCase("submitted")]),
    (.onboardingStep, ["step_index": .int(1), "step_name": .enumCase("basics")]),
    (.onboardingComplete, ["n_steps_filled": .int(4), "used_draft_resume": .bool(false)]),
    (.flowCancel, ["flow": .enumCase("bind"), "from_screen": .enumCase("bind_enter_code")]),
    (.workoutLogStart, ["source": .enumCase("training")]),
    (
      .setLogged,
      [
        "exercise_id": .id(identity), "set_index": .int(1), "has_video": .bool(false),
        "outcome": .enumCase("completed"),
      ]
    ),
    (.workoutLogSave, ["n_sets": .int(5), "duration_ms": .int(365000)]),
    (.progressViewed, ["tab": .enumCase("intensity")]),
  ]
}

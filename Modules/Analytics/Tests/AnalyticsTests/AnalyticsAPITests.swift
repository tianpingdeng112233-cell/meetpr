import Foundation
import Testing

@testable import Analytics

@Test func disabledCoreProducesNoDiskQueueWrites() async throws {
  let directory = try makeTemporaryDirectory()
  let queue = EventQueueStore(directory: directory)
  let core = AnalyticsCore(queue: queue)
  await core.configure(
    AnalyticsConfiguration(
      baseURL: try #require(URL(string: "https://example.com")),
      transport: { _, _ in throw TestError.transport },
      accessTokenProvider: { nil },
      mode: .disabled,
      privacyNoticeConfirmed: false,
      appVersion: "Demo",
      build: "Demo",
      crashDirectory: directory.appending(path: "crash")))
  await core.track(.appOpen, props: ["cold": .bool(true)])

  #expect(await queue.count() == 0)
  #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "events.json").path))
}

@Test func runtimeDisabledAnalyticsNeverConstructsItsDiskBackedCore() throws {
  let constructions = LockedCounter()
  let analytics = Analytics(makeCore: {
    constructions.increment()
    return AnalyticsCore()
  })
  analytics.prepare(mode: .disabled)
  analytics.configure(
    baseURL: try #require(URL(string: "https://example.com")),
    transport: { _, _ in throw TestError.transport },
    accessTokenProvider: { nil },
    mode: .disabled)
  analytics.track(.appOpen, props: ["cold": .bool(true)])

  #expect(constructions.value == 0)
}

@Test func feedbackTextIsTrimmedAndCappedAtFiveHundredCharacters() async throws {
  let queue = EventQueueStore(directory: try makeTemporaryDirectory())
  let core = AnalyticsCore(queue: queue)
  let signal = try #require(
    await core.prepareFrictionFeedback(
      flow: .recordSet, fromScreen: .todayWorkout, trigger: .reEdit))
  await core.submitFrictionText(
    eventID: signal.eventID,
    flow: .recordSet,
    fromScreen: .todayWorkout,
    trigger: .reEdit,
    text: "  " + String(repeating: "好", count: 600) + "  "
  )

  let payload = try #require(await queue.feedback().first)
  #expect(payload.text.count == 500)
  #expect(!payload.text.hasPrefix(" "))
}

@Test func frictionSignalAndTextUseSeparateEndpointsWithSameEventID() async throws {
  let queue = EventQueueStore(directory: try makeTemporaryDirectory())
  let recorder = RequestRecorder()
  let core = AnalyticsCore(queue: queue)
  await core.configure(
    AnalyticsConfiguration(
      baseURL: try #require(URL(string: "https://example.com")),
      transport: { request, body in
        await recorder.append(request, body: body)
        if request.url?.path == "/events/config" {
          return (
            try JSONSerialization.data(
              withJSONObject: ["enabled": true, "sample_rate": 1.0]),
            try makeHTTPResponse(status: 200, url: try #require(request.url))
          )
        }
        return (Data(), try makeHTTPResponse(status: 204, url: try #require(request.url)))
      },
      accessTokenProvider: { "fixture" },
      mode: .live,
      privacyNoticeConfirmed: true,
      appVersion: "1.0",
      build: "10",
      crashDirectory: try makeTemporaryDirectory()))
  let context = try #require(
    await core.prepareFrictionFeedback(
      flow: .recordSet, fromScreen: .todayWorkout, trigger: .reEdit))
  await core.submitFrictionText(
    eventID: context.eventID,
    flow: .recordSet,
    fromScreen: .todayWorkout,
    trigger: .reEdit,
    text: "重量输入不顺手")
  await core.track(.appOpen, props: ["cold": .bool(true)])

  let requests = await recorder.snapshot()
  let eventsRequest = try #require(requests.first { $0.0.url?.path == "/events" })
  let feedbackRequest = try #require(
    requests.first { $0.0.url?.path == "/events/feedback" })
  expectSigned(eventsRequest.0, feedbackRequest.0)
  let eventsBody = try #require(
    try JSONSerialization.jsonObject(with: eventsRequest.1) as? [String: Any])
  let events = try #require(eventsBody["events"] as? [[String: Any]])
  let signal = try #require(events.first { $0["name"] as? String == "friction_feedback" })
  let feedback = try #require(
    try JSONSerialization.jsonObject(with: feedbackRequest.1) as? [String: Any])

  #expect(UUID(uuidString: signal["event_id"] as? String ?? "") == context.eventID)
  #expect(UUID(uuidString: feedback["event_id"] as? String ?? "") == context.eventID)
  #expect(feedback["app_version"] as? String == "1.0")
  #expect(feedback["build"] as? String == "10")
  #expect(feedback["text"] as? String == "重量输入不顺手")
}

private func expectSigned(_ requests: URLRequest...) {
  for request in requests {
    #expect(request.value(forHTTPHeaderField: "X-MeetPR-Event-Auth") == "required")
  }
}

@Test(arguments: [false, true])
func beforeConsentNoCoreNoTrackNoFeedbackNoNetwork(previouslyAccepted: Bool) async throws {
  let constructions = LockedCounter()
  let recorder = RequestRecorder()
  let analytics = Analytics(makeCore: {
    constructions.increment()
    return AnalyticsCore(installCrashCapture: { _, _ in nil })
  })
  analytics.configure(
    baseURL: try #require(URL(string: "https://example.com")),
    transport: { request, body in
      await recorder.append(request, body: body)
      throw TestError.transport
    }, accessTokenProvider: { nil }, privacyNoticeConfirmed: previouslyAccepted,
    stillConsented: { !previouslyAccepted })
  #expect(!analytics.canCollect)
  analytics.track(.appOpen)
  let feedback = await analytics.prepareFrictionFeedback(
    flow: .recordSet, fromScreen: .todayWorkout, trigger: .reEdit)
  #expect(feedback == nil)
  #expect(constructions.value == 0)
  #expect(await recorder.snapshot().isEmpty)
}

@Test func collectionStartsWithOnlyNewEventsAndStopsAfterWithdrawal() async throws {
  let folder = try makeTemporaryDirectory().appending(path: "queue")
  let suite = UUID().uuidString
  defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
  let recorder = RequestRecorder()
  let queue = EventQueueStore(directory: folder)
  let core = AnalyticsCore(
    queue: queue,
    session: AnalyticsSessionStore(defaults: try #require(UserDefaults(suiteName: suite))),
    installCrashCapture: { _, _ in nil }, updateCrashCapture: { _ in })
  let decisions = LockedCounter()
  let config = AnalyticsConfiguration(
    baseURL: try #require(URL(string: "https://example.invalid")),
    transport: { request, body in
      await recorder.append(request, body: body)
      return (Data(), try makeHTTPResponse(status: 204))
    }, accessTokenProvider: { nil }, mode: .live, privacyNoticeConfirmed: true,
    appVersion: "1.0", build: "51", crashDirectory: folder.appending(path: "crash"),
    permit: CollectionPermit(consent: { decisions.value == 1 }))

  // The previous version's decision is stale even if a caller cached a positive flag.
  await core.configure(config)
  await core.track(.appOpen, props: ["cold": .bool(true)])
  await core.startCollection()
  #expect(await queue.count() == 0)
  #expect(!FileManager.default.fileExists(atPath: folder.path))
  #expect(await recorder.count() == 0)

  decisions.increment()
  await core.configure(config)
  await core.track(.screenView, props: ["screen": .enumCase("today_workout")])
  #expect(await queue.count() == 1)
  await core.startCollection()
  let requests = await recorder.snapshot()
  let posts = requests.filter { $0.0.url?.path == "/events" }
  #expect(posts.count == 1)
  let body = try #require(posts.first?.1)
  let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
  let rows = try #require(payload["events"] as? [[String: Any]])
  #expect(rows.compactMap { $0["name"] as? String } == ["screen_view"])
  decisions.increment()
  await core.track(.appOpen, props: ["cold": .bool(false)])
  await core.startCollection()
  #expect(await queue.count() == 0)
  #expect(await recorder.count() == requests.count)
}

@Test func withdrawalCancelsUploadAndDropsPendingUsageData() async throws {
  let directory = try makeTemporaryDirectory()
  defer { try? FileManager.default.removeItem(at: directory) }
  let queue = EventQueueStore(directory: directory)
  let core = AnalyticsCore(queue: queue, installCrashCapture: { _, _ in nil })
  let analytics = Analytics(directory: directory, makeCore: { core })
  let started = LockedCounter()
  let cancelled = LockedCounter()
  await queue.enqueue(makeEvent())
  analytics.configure(
    baseURL: try #require(URL(string: "https://example.invalid")),
    transport: { request, _ in
      if request.httpMethod == "POST" {
        try await withTaskCancellationHandler {
          started.increment()
          try await Task.sleep(for: .seconds(5))
        } onCancel: {
          cancelled.increment()
        }
      }
      return (Data(), try makeHTTPResponse(status: 204))
    }, accessTokenProvider: { nil }, privacyNoticeConfirmed: true)
  defer { analytics.stopCollection() }
  for _ in 0..<100 where started.value == 0 {
    try await Task.sleep(for: .milliseconds(10))
  }
  try #require(started.value == 1)
  try #require(await EventQueueStore(directory: directory).count() == 1)
  analytics.stopCollection(discardPending: true)
  #expect(!analytics.canCollect)
  #expect(cancelled.value == 1)
  #expect(await EventQueueStore(directory: directory).count() == 0)
  // An enqueue already dispatched to the queue actor must not recreate deleted files.
  await queue.enqueue(makeEvent())
  #expect(!FileManager.default.fileExists(atPath: directory.path))
  #expect(started.value == 1)
}

private enum TestError: Error {
  case transport
}

private final class LockedCounter: @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0

  var value: Int { lock.withLock { count } }

  func increment() {
    lock.withLock { count += 1 }
  }
}

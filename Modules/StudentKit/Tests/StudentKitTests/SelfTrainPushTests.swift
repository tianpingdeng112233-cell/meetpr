import CoreModels
import Foundation
import Testing
import ViewInspector

@testable import StudentKit

@MainActor struct SelfTrainPushTests {
  @MainActor final class Pending: StudentPushRouting {
    var pendingTap: PushRouteIntent? { pendingRoute }
    private(set) var pendingRouteRevision = 0
    var pendingRoute: PushRouteIntent? { didSet { pendingRouteRevision += 1 } }
    func consumePendingRoute(_ route: PushRouteIntent) {
      if pendingRoute == route { pendingRoute = nil }
    }
  }

  @Test func repeatedTapOnSameChatSurvivesFirstRejection() async {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.regular.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "test" })
    defer { store.stop() }
    let pending = Pending()
    let message = PushRouteIntent.chatMessage(conversationID: UUID())
    pending.pendingRoute = message
    await store.routePush(pending) { _ in
      pending.pendingRoute = message
      return false
    }
    #expect(pending.pendingRoute == message)
    #expect(store.ledger.mode == .independent)
  }

  @Test func rejectedChatIsConsumedAndNextTapCanRetry() async {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.regular.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "test" })
    defer { store.stop() }
    let pending = Pending()
    let message = PushRouteIntent.chatMessage(conversationID: UUID())
    pending.pendingRoute = message
    await store.routePush(pending) { _ in false }
    #expect(pending.pendingRoute == nil)
    #expect(store.ledger.mode == .independent)
    pending.pendingRoute = message
    await store.routePush(pending) { _ in true }
    #expect(store.ledger.mode == .coached)
    #expect(pending.pendingRoute == message)
  }

  @Test(arguments: [true, false])
  func delayedChatDoesNotBlockEditsOrOverrideANewerPush(cancel: Bool) async {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.regular.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "test" })
    defer { store.stop() }
    let pending = Pending()
    let message = PushRouteIntent.chatMessage(conversationID: UUID())
    pending.pendingRoute = message
    let started = AsyncStream.makeStream(of: Void.self)
    let resume = AsyncStream.makeStream(of: Void.self)
    let task = Task {
      await store.routePush(pending) { _ in
        started.continuation.finish()
        for await _ in resume.stream { break }
        return true
      }
    }
    for await _ in started.stream { break }
    store.setCompletionReminder(false)
    await store.finishEdits()
    #expect(store.ledger.completeAll)
    let next = PushRouteIntent.planUpdated(studentID: UUID(), planID: UUID())
    if cancel { task.cancel() } else { pending.pendingRoute = next }
    resume.continuation.finish()
    await task.value
    #expect(store.ledger.mode == .independent)
    #expect(pending.pendingRoute == (cancel ? message : next))
  }
}

extension SelfTrainPushTests {
  @Test(arguments: [true, false])
  func chatWaitsForRecoveryUnlessUserNavigates(navigate: Bool) async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.regular.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "test" })
    defer { store.stop() }
    let pending = Pending()
    let message = PushRouteIntent.chatMessage(conversationID: UUID())
    pending.pendingRoute = message
    var attempts = 0
    await store.routePush(pending) { _ in
      attempts += 1
      if attempts == 1 { throw URLError(.notConnectedToInternet) }
      if attempts == 2 { throw URLError(.timedOut) }
      return true
    }
    #expect(pending.pendingRoute == message)
    #expect(store.ledger.mode == .independent)
    await store.retryChatPush()
    #expect(pending.pendingRoute == message)
    #expect(store.ledger.mode == .independent)
    if navigate { store.picker = .start }
    await store.retryChatPush()
    await store.retryChatPush()
    #expect(attempts == (navigate ? 2 : 3))
    #expect(store.ledger.mode == (navigate ? .independent : .coached))
    #expect(pending.pendingRoute == (navigate ? nil : message))
  }
}

extension SelfTrainPushTests {
  @Test func acceptanceOpensCoachAndLetsGateConfirmWelcome() async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let request = BindFixtures.request(
      status: .accepted, firstRun: .init(bindingPlanCount: 0, hasSettledDay: false))
    let seed = SelfDemo.regular.seed()
    let store = SelfTrainStore(
      student: request.studentId, file: file, api: SelfDemo.client(seed), seed: seed,
      token: { "test" })
    defer { store.stop() }
    let pending = Pending()
    pending.pendingRoute = .bindAccepted(studentID: nil)
    await store.routePush(pending)
    #expect(store.coachVisible)
    #expect(pending.pendingRoute == nil)
    let gate = makeGate(mine: .success(request)).gate
    await gate.load()
    #expect(gate.state == .welcome(request))
  }
}

extension SelfTrainPushTests {
  @Test func coachedTabWaitsForVerificationAndReconnectDeliversOnce() async {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfLedger()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "test" })
    defer { store.stop() }
    let pending = Pending()
    let message = PushRouteIntent.chatMessage(conversationID: UUID())
    pending.pendingRoute = message
    #expect(store.visibleRoute(message) == nil)
    var attempts = 0
    await store.routePush(pending) { _ in
      attempts += 1
      if attempts == 1 { throw URLError(.notConnectedToInternet) }
      return true
    }
    #expect(store.visibleRoute(message) == nil)
    await store.monitorChatRecovery(Reconnect())
    #expect(store.visibleRoute(message) == message)
    pending.consumePendingRoute(message)
    #expect(store.visibleRoute(message) == nil)
    await store.retryChatPush()
    #expect(attempts == 2)
  }

  private struct Reconnect: UploadNetworkMonitoring {
    let updates = AsyncStream<Bool> { continuation in
      continuation.yield(false)
      continuation.yield(true)
      continuation.yield(true)
      continuation.finish()
    }
  }
}

extension SelfTrainPushTests {
  @Test func openingReportCancelsPendingChat() async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.regular.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "test" })
    defer { store.stop() }
    let workout = try #require(store.ledger.history.first)
    store.rewardID = workout.id
    let pending = Pending()
    pending.pendingRoute = .chatMessage(conversationID: UUID())
    await store.routePush(pending) { _ in throw URLError(.timedOut) }
    let reward = SelfReward(store: store, workout: workout)
    try reward.inspect().find(button: selfText("reward.report")).tap()
    #expect(pending.pendingRoute == nil)
  }
}

extension SelfTrainPushTests {
  @Test func verifiedChatReopensFailedBindingGate() async {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let request = BindFixtures.request(status: .accepted)
    let gate = makeGate(
      mine: .failure(URLError(.notConnectedToInternet)), extraMine: [.success(request)]
    ).gate
    await gate.load()
    let seed = SelfDemo.regular.seed()
    let store = SelfTrainStore(
      student: request.studentId, file: file, api: SelfDemo.client(seed), seed: seed,
      token: { "test" })
    defer { store.stop() }
    let pending = Pending()
    let message = PushRouteIntent.chatMessage(conversationID: UUID())
    pending.pendingRoute = message
    var online = false
    await store.routePush(pending) { _ in
      guard online else { throw URLError(.notConnectedToInternet) }
      return true
    }
    await store.retryFailedBindingForChat(gate)
    #expect(gate.state == .failed)
    online = true
    await store.retryChatPush()
    await store.retryFailedBindingForChat(gate)
    #expect(gate.state == .bound(request))
    #expect(store.visibleRoute(message) == message)
  }
}

extension SelfTrainPushTests {
  @Test func cameraDefersBindingChatAndPlansUntilDismissal() async {
    let student = UUID()
    let routes: [PushRouteIntent] = [
      .bindAccepted(studentID: nil), .chatMessage(conversationID: UUID()),
      .planShifted(studentID: student, planID: UUID()),
      .planShiftUndone(studentID: student, planID: UUID()),
      .planUpdated(studentID: student, planID: UUID()),
      .planPublished(studentID: student, planID: UUID()),
    ]
    for route in routes {
      let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: file) }
      let seed = SelfDemo.regular.seed()
      let store = SelfTrainStore(
        student: student, file: file, api: SelfDemo.client(seed), seed: seed, token: { "test" })
      defer { store.stop() }
      let pending = Pending()
      store.cameraPresented = true
      pending.pendingRoute = route
      await store.routePush(pending) { _ in true }
      #expect(!store.coachVisible)
      #expect(pending.pendingTap == route)
      await store.cameraDismissed()
      #expect(store.coachVisible)
      #expect(
        store.visibleRoute(pending.pendingTap)
          == (route == .bindAccepted(studentID: nil) ? nil : route))
    }
  }

  @Test(arguments: [true, false])
  func deferredTapExpiresOnStopOrReplacement(stop: Bool) async {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.regular.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "test" })
    defer { store.stop() }
    let pending = Pending()
    store.cameraPresented = true
    pending.pendingRoute = .bindAccepted(studentID: nil)
    await store.routePush(pending)
    if stop { store.stop() } else { pending.pendingRoute = .bindAccepted(studentID: nil) }
    await store.cameraDismissed()
    #expect(!store.coachVisible)
    if !stop { #expect(pending.pendingTap == .bindAccepted(studentID: nil)) }
  }
}

extension SelfTrainPushTests {
  @Test(arguments: [true, false])
  func acceptedBindingBelongsToRecipient(matches: Bool) async {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.regular.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "test" })
    defer { store.stop() }
    let recipient = matches ? store.student : UUID()
    let payload = PushPayloadValues(kind: "bind_accepted", studentID: recipient.uuidString)
    let pending = Pending()
    pending.pendingRoute = PushPayloadParser.route(from: payload)
    #expect(pending.pendingRoute == .bindAccepted(studentID: recipient))
    await store.routePush(pending)
    #expect(pending.pendingTap == nil)
    #expect(store.coachVisible == matches)
    #expect(!store.coachIntent)
  }
}

import CoreModels
import Foundation
import Testing

@testable import StudentKit

@MainActor struct SelfTrainPushTests {
  @MainActor final class Pending: StudentPushRouting {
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

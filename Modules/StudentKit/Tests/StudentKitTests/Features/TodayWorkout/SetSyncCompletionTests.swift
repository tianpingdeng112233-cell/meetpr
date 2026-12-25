import Foundation
import RepositoryContracts
import Testing

@testable import StudentKit

@Suite @MainActor struct SetSyncCompletionTests {
  @Test func emptyQueueGoesStraightToReward() async throws {
    let queue = try makeQueue()
    let coordinator = SetSyncCompletionCoordinator(queue: queue)
    #expect(await coordinator.prepare(dayID: UUID()))
    #expect(coordinator.phase == .idle)
  }

  @Test func timeoutDoesNotRewardAndRetryStartsNewDeadline() async throws {
    let clock = SetSyncTestClock()
    let queue = try makeQueue()
    let day = UUID()
    try queue.enqueue(dayID: day, trainingDate: Date(), draft: SetSyncQueueTests.draft())
    let coordinator = SetSyncCompletionCoordinator(queue: queue, sleep: { await clock.sleep() })
    let attempt = Task { await coordinator.prepare(dayID: day) }
    await clock.waitUntilSleeping()
    #expect(coordinator.phase == .syncing)
    clock.advance()
    #expect(!(await attempt.value))
    #expect(coordinator.phase == .failed)
    let retry = Task { await coordinator.prepare(dayID: day, retry: true) }
    await clock.waitUntilSleeping()
    #expect(coordinator.phase == .syncing)
    await queue.drain()
    #expect(await retry.value)
    #expect(coordinator.phase == .idle)
    clock.advance()
  }

  @Test func rejectionFailsImmediatelyAndLeavingResets() async throws {
    let queue = try SetSyncQueue(studentID: UUID(), storage: MemorySetSyncStorage()) { _ in
      throw SetSyncFailure.rejected
    }
    let day = UUID()
    try queue.enqueue(dayID: day, trainingDate: Date(), draft: SetSyncQueueTests.draft())
    await queue.drain()
    let coordinator = SetSyncCompletionCoordinator(queue: queue)
    #expect(!(await coordinator.prepare(dayID: day)))
    #expect(coordinator.phase == .failed)
    coordinator.reset()
    #expect(coordinator.phase == .idle)
  }

  @Test func durableGateRequiresBothInputsAndCallsCompletionOnce() async throws {
    let storage = MemorySetSyncStorage()
    let student = UUID()
    let day = UUID()
    let gate = try WorkoutCompletionGate(studentID: student, storage: storage)
    try gate.request(dayID: day)
    var calls = 0
    let complete: @MainActor () async throws -> PlanDayCompletion = {
      calls += 1
      return PlanDayCompletion(
        id: UUID(), dayID: day, studentID: student,
        source: "manual", completedAt: Date())
    }
    #expect(
      try await gate.completeIfReady(
        dayID: day, setsSynced: false,
        videosDelivered: true, complete: complete) == nil)
    #expect(
      try await gate.completeIfReady(
        dayID: day, setsSynced: true,
        videosDelivered: false, complete: complete) == nil)
    let restored = try WorkoutCompletionGate(studentID: student, storage: storage)
    #expect(restored.pendingDays == [day])
    #expect(
      try await restored.completeIfReady(
        dayID: day, setsSynced: true,
        videosDelivered: true, complete: complete) != nil)
    #expect(
      try await restored.completeIfReady(
        dayID: day, setsSynced: true,
        videosDelivered: true, complete: complete) == nil)
    #expect(calls == 1)
    let saved = try #require(storage.read(account: student, name: "completion"))
    #expect(try JSONSerialization.jsonObject(with: saved) as? [AnyHashable] == [])
  }

  @Test(arguments: [false, true])
  func finishLaterClearedDuringSendPreservesOnlyARealReceipt(fails: Bool) async throws {
    let storage = MemorySetSyncStorage()
    let student = UUID()
    let day = UUID()
    let gate = try WorkoutCompletionGate(studentID: student, storage: storage)
    try gate.request(dayID: day, finishLater: true)
    try gate.waitForVideos(dayID: day, trainingDate: .now, startedAt: .now)
    let clock = SetSyncTestClock()
    let receipt = PlanDayCompletion(
      id: UUID(), dayID: day, studentID: student, source: "manual", completedAt: .now)
    let sending = Task {
      try await gate.completeIfReady(dayID: day, setsSynced: true, videosDelivered: true) {
        await clock.sleep()
        if fails { throw URLError(.badServerResponse) }
        return receipt
      }
    }
    await clock.waitUntilSleeping()
    try gate.discardFinishLater(dayID: day)
    #expect(throws: PlanDayCompletionError.self) { try gate.request(dayID: day, fill: []) }
    // A restart before the response must not resurrect the cleared request,
    // even if the student records a fresh result before reconnecting.
    let restarted = try WorkoutCompletionGate(studentID: student, storage: storage)
    #expect(restarted.pendingDays.isEmpty)
    #expect(restarted.videoWait(dayID: day) == nil)
    clock.advance()
    do {
      let result = try await sending.value
      #expect(!fails && result?.id == receipt.id)
    } catch is URLError {
      #expect(fails)
    }
    let restored = try WorkoutCompletionGate(studentID: student, storage: storage)
    #expect(restored.pendingDays.isEmpty)
    #expect(restored.completedResult(dayID: day)?.id == (fails ? nil : receipt.id))
    if fails { #expect(restored.videoWait(dayID: day) == nil) }
  }

  @Test func finishLaterClearedDuringSendKeepsReceiptIfStorageFails() async throws {
    let storage = ReceiptStorage()
    let student = UUID()
    let day = UUID()
    let gate = try WorkoutCompletionGate(studentID: student, storage: storage)
    try gate.request(dayID: day, finishLater: true)
    try gate.waitForVideos(dayID: day, trainingDate: .now, startedAt: .now)
    var rolledBack = false
    gate.onDiscardFinishLater = { _, _ in rolledBack = true }
    let receipt = PlanDayCompletion(
      id: UUID(), dayID: day, studentID: student, source: "manual", completedAt: .now)
    do {
      _ = try await gate.completeIfReady(dayID: day, setsSynced: true, videosDelivered: true) {
        try gate.discardFinishLater(dayID: day)
        storage.writable = false
        return receipt
      }
      Issue.record("Expected a receipt write failure")
    } catch let error as CocoaError {
      #expect(error.code == .fileWriteOutOfSpace)
    }
    #expect(!rolledBack)
    #expect(gate.pendingDays.isEmpty)
    #expect(gate.completedResult(dayID: day)?.id == receipt.id)
    storage.writable = true
    let restarted = try WorkoutCompletionGate(studentID: student, storage: storage)
    #expect(restarted.pendingDays.isEmpty)
  }

  private func makeQueue() throws -> SetSyncQueue {
    try SetSyncQueue(studentID: UUID(), storage: MemorySetSyncStorage()) { .planned($0.plannedLog) }
  }
}

@MainActor private final class ReceiptStorage: SetSyncStorage {
  let memory = MemorySetSyncStorage()
  var writable = true

  func read(account: UUID, name: String) -> Data? { memory.read(account: account, name: name) }
  func write(_ data: Data, account: UUID, name: String) throws {
    guard writable else { throw CocoaError(.fileWriteOutOfSpace) }
    memory.write(data, account: account, name: name)
  }
}

@MainActor final class SetSyncTestClock {
  private var sleepers: [CheckedContinuation<Void, Never>] = []
  private var observers: [CheckedContinuation<Void, Never>] = []
  func sleep() async {
    await withCheckedContinuation { continuation in
      sleepers.append(continuation)
      for continuation in observers { continuation.resume() }
      observers = []
    }
  }
  func waitUntilSleeping() async {
    if !sleepers.isEmpty { return }
    await withCheckedContinuation { observers.append($0) }
  }
  func advance() {
    let current = sleepers
    sleepers = []
    for continuation in current { continuation.resume() }
  }
}

@MainActor func waitForSetSync(_ condition: @MainActor () -> Bool) async throws {
  for _ in 0..<200 {
    if condition() { return }
    try await Task.sleep(for: .milliseconds(5))
  }
  Issue.record("Set sync condition did not finish")
}

@MainActor
@Test func offlineRejectedRowsRequireExplicitRetryBeforeDeferredCompletion() async throws {
  var rejects = true
  var offline = false
  let student = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let day = plan.days[0]
  let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) { record in
    if rejects { throw SetSyncFailure.rejected }
    if offline { throw URLError(.notConnectedToInternet) }
    return .planned(record.plannedLog)
  }
  let harness = VideoUploadHarness()
  let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
  let session = StudentSetSyncSession(
    queue: queue, plans: plans, videos: harness.manager, onLogout: {})
  defer { session.stop() }
  try queue.enqueue(dayID: day.id, trainingDate: day.date, draft: SetSyncQueueTests.draft())
  await queue.drain()
  rejects = false
  offline = true
  try queue.enqueue(dayID: day.id, trainingDate: day.date, draft: SetSyncQueueTests.draft())
  await queue.drain()
  #expect(queue.isOffline)
  #expect(queue.hasRejected(dayID: day.id))
  let coordinator = SetSyncCompletionCoordinator(queue: queue)
  #expect(!(await coordinator.prepare(dayID: day.id)))
  #expect(await coordinator.prepare(dayID: day.id, retry: true))
  #expect(coordinator.phase == .idle)
  #expect(!queue.hasRejected(dayID: day.id))
  offline = false
  await queue.drain()
  #expect(queue.pendingCount == 0)
}

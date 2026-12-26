import CoreModels
import Foundation
import Networking
import RepositoryContracts
import Testing

@testable import StudentKit

private func routine(_ name: String, doneAt: Date? = nil) -> PreTrainingWarmup {
  .init(sections: [.init("通用", exercises: [.init(name)])], doneAt: doneAt)
}

private actor WarmupServer: StudentPlanRepository {
  let fresh: StudentPlanView?
  var errors: [any Error]
  var requests: [UUID] = []
  var reads = 0

  init(_ errors: [any Error] = [], fresh: StudentPlanView? = nil) {
    self.errors = errors
    self.fresh = fresh
  }

  func completeWarmup(id: UUID, studentID: UUID) async throws -> PreTrainingWarmup {
    requests.append(id)
    if !errors.isEmpty { throw errors.removeFirst() }
    return routine("已定格", doneAt: Date(timeIntervalSince1970: 100))
  }

  func freshWarmupPlan(id: UUID, studentID: UUID) async throws -> StudentPlanView? {
    reads += 1
    return reads == 1 ? fresh : nil
  }

  func fetchCurrentPlan(studentID: UUID) async throws -> StudentPlanView? { nil }
  func fetchCycleDays(studentID: UUID) async throws -> [StudentPlanDay] { [] }
}

@Suite @MainActor struct WarmupSyncTests {
  let student = UUID()
  let cycle = UUID()
  let day = StudentPlanDay(
    id: UUID(), weekNumber: 3, dayOfWeek: 2, date: .now, warmup: routine("本机"),
    exercises: StudentDemoSeed.makePlanView().days[0].exercises)

  @Test func offlineRelaunchAndAccountIsolation() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let storage = FileSetSyncStorage(directory: directory)
    let server = WarmupServer([URLError(.notConnectedToInternet)])
    let first = WarmupSync(studentID: student, plans: server, storage: storage)
    first.finish(day, planID: cycle)
    #expect(first.routine(for: day, planID: cycle)?.doneAt != nil)
    await first.worker?.value
    first.stop()
    let other = WarmupSync(studentID: UUID(), plans: server, storage: storage)
    other.retry()
    await other.worker?.value
    #expect(other.routine(for: day, planID: cycle)?.doneAt == nil)
    #expect(await server.requests == [day.id])
    let next = WarmupSync(studentID: student, plans: server, storage: storage)
    #expect(next.routine(for: day, planID: cycle)?.doneAt != nil)
    next.retry()
    next.retry()
    await next.worker?.value
    next.finish(day, planID: cycle)
    await next.worker?.value
    #expect(await server.requests == [day.id, day.id])
    #expect(next.pendingCount == 0)
  }

  @Test func latePlanBeforeReceiptCannotClearLocalCompletion() async {
    let server = WarmupServer([URLError(.timedOut)])
    let sync = WarmupSync(studentID: student, plans: server, storage: MemorySetSyncStorage())
    defer { sync.stop() }
    sync.finish(day, planID: cycle)
    var late = day
    late.warmup = routine("旧响应")
    #expect(sync.routine(for: late, planID: cycle)?.sections == day.warmup?.sections)
    await sync.worker?.value
    #expect(sync.routine(for: late, planID: cycle)?.doneAt != nil)
    #expect(sync.routine(for: late, planID: UUID())?.doneAt == nil)
    #expect(sync.pendingCount == 1)
  }

  @Test func latePlanAndCacheAfterReceiptKeepFrozenContent() async {
    let server = WarmupServer()
    let storage = MemorySetSyncStorage()
    let sync = WarmupSync(studentID: student, plans: server, storage: storage)
    sync.finish(day, planID: cycle)
    await sync.worker?.value
    let receipt = routine("已定格", doneAt: Date(timeIntervalSince1970: 100))
    #expect(sync.routine(for: day, planID: cycle) == receipt)
    let restored = WarmupSync(studentID: student, plans: server, storage: storage)
    var stale = day
    stale.warmup = nil
    #expect(restored.routine(for: stale, planID: cycle) == receipt)
    #expect(restored.pendingCount == 0)
  }
}

private func failure(_ status: Int, _ code: String) -> APIError {
  .httpStatus(status, Data(#"{"error":"\#(code)"}"#.utf8))
}

extension WarmupSyncTests {
  @Test(arguments: [403, 404])
  func rebuiltDayResendsOnlyToSamePlanWeekAndWeekday(_ status: Int) async {
    let moved = StudentPlanDay(
      id: UUID(), weekNumber: 3, dayOfWeek: 2, date: .distantFuture, warmup: routine("新"),
      exercises: day.exercises)
    let wrongWeek = StudentPlanDay(
      id: UUID(), weekNumber: 4, dayOfWeek: 2, date: day.date, warmup: routine("错误"),
      exercises: day.exercises)
    let plan = StudentPlanView(
      cycleID: cycle, weekIndex: 3, startDate: day.date, days: [wrongWeek, moved])
    let server = WarmupServer([failure(status, "NOT_PLAN_STUDENT")], fresh: plan)
    let sync = WarmupSync(studentID: student, plans: server, storage: MemorySetSyncStorage())
    defer { sync.stop() }
    sync.finish(day, planID: cycle)
    await sync.worker?.value
    #expect(await server.requests == [day.id, moved.id])
    #expect(sync.routine(for: moved, planID: cycle)?.doneAt != nil)
    #expect(sync.routine(for: wrongWeek, planID: cycle)?.doneAt == nil)
    #expect(sync.pendingCount == 0)
  }

  @Test(arguments: ["done", "missing", "otherPlan", "sameID", "wrongDay"])
  func rebuiltDayWithoutEligibleReplacementDoesNotSend(_ reason: String) async {
    let replacement = StudentPlanDay(
      id: reason == "sameID" ? day.id : UUID(), weekNumber: 3,
      dayOfWeek: reason == "wrongDay" ? 4 : 2, date: day.date,
      warmup: reason == "missing" ? nil : routine("新", doneAt: reason == "done" ? .now : nil),
      exercises: day.exercises)
    let plan = StudentPlanView(
      cycleID: reason == "otherPlan" ? UUID() : cycle, weekIndex: 3,
      startDate: day.date, days: [replacement])
    let server = WarmupServer([failure(403, "NOT_PLAN_STUDENT")], fresh: plan)
    let sync = WarmupSync(studentID: student, plans: server, storage: MemorySetSyncStorage())
    defer { sync.stop() }
    sync.finish(day, planID: cycle)
    await sync.worker?.value
    #expect(await server.requests == [day.id])
    #expect(sync.pendingCount == 0)
    #expect(sync.routine(for: replacement, planID: plan.cycleID) == replacement.warmup)
  }

  @Test(arguments: ["WARMUP_NOT_AVAILABLE", "PLAN_NOT_ACTIVE", "PLAN_DAY_REST"])
  func conflictDropsAndRefreshes(_ code: String) async {
    let server = WarmupServer([failure(409, code)])
    let sync = WarmupSync(studentID: student, plans: server, storage: MemorySetSyncStorage())
    defer { sync.stop() }
    var refreshed: UUID?
    sync.onRefresh = { slot, _ in refreshed = slot.planID }
    sync.finish(day, planID: cycle)
    await sync.worker?.value
    #expect(refreshed == cycle)
    #expect(sync.pendingCount == 0)
    #expect(sync.routine(for: day, planID: cycle)?.doneAt == nil)
  }

  @Test(arguments: [401, 429, 500, 503])
  func retryableResponsesSurviveUntilRecovery(_ status: Int) async throws {
    let server = WarmupServer([status == 401 ? APIError.authInvalid : failure(status, "RETRY")])
    let sync = WarmupSync(studentID: student, plans: server, storage: MemorySetSyncStorage())
    defer { sync.stop() }
    let stream = AsyncStream.makeStream(of: Bool.self)
    sync.start(network: WarmupNetwork(updates: stream.stream))
    sync.finish(day, planID: cycle)
    await sync.worker?.value
    #expect(sync.pendingCount == 1)
    stream.continuation.yield(true)
    try await waitForSetSync { sync.pendingCount == 0 }
    stream.continuation.finish()
    #expect(await server.requests == [day.id, day.id])
  }
}

private struct WarmupNetwork: UploadNetworkMonitoring {
  let updates: AsyncStream<Bool>
}

@MainActor private final class FaultyWarmupStorage: SetSyncStorage {
  let memory = MemorySetSyncStorage()
  var unavailable = false

  func read(account: UUID, name: String) throws -> Data? {
    if unavailable { throw CocoaError(.fileReadNoPermission) }
    return memory.read(account: account, name: name)
  }

  func write(_ data: Data, account: UUID, name: String) throws {
    if unavailable { throw CocoaError(.fileWriteOutOfSpace) }
    memory.write(data, account: account, name: name)
  }
}

extension WarmupSyncTests {
  @Test func failedStorageDoesNotClaimSuccessOrLoseEarlierWrites() async {
    let storage = FaultyWarmupStorage()
    let server = WarmupServer([URLError(.notConnectedToInternet)])
    let first = WarmupSync(studentID: student, plans: server, storage: storage)
    first.finish(day, planID: cycle)
    await first.worker?.value
    first.stop()
    storage.unavailable = true
    let next = WarmupSync(studentID: student, plans: server, storage: storage)
    let another = UUID()
    #expect(!next.finish(day, planID: another))
    #expect(next.routine(for: day, planID: another)?.doneAt == nil)
    storage.unavailable = false
    #expect(next.finish(day, planID: another))
    #expect(next.pendingCount == 2)
    next.stop()
    let restored = WarmupSync(studentID: student, plans: server, storage: storage)
    #expect(restored.pendingCount == 2)
    storage.unavailable = true
    #expect(!restored.finish(day, planID: UUID()))
    #expect(restored.pendingCount == 2)
  }

  @Test func delayedConflictRefreshDoesNotChangeAnotherSelectedDay() async throws {
    let base = StudentDemoSeed.makePlanView()
    let plan = base.updatingDates { day in
      var copy = day
      copy.warmup = routine("初版")
      return copy
    }
    let updated = plan.updatingDates { day in
      var copy = day
      if day.id == plan.days[2].id { copy.warmup = nil }
      return copy
    }
    let model = TodayWorkoutViewModel(
      plans: WarmupServer(fresh: updated), logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: plan.days[2].id, studentID: student, preloadedPlan: plan)
    await model.load(dayID: plan.days[3].id, studentID: student, preloadedPlan: plan)
    model.warmups?.onRefresh?(.init(plan.days[2], planID: plan.cycleID), updated.days[2])
    #expect(model.currentDay?.id == plan.days[3].id)
    #expect(model.warmup(for: plan.days[2]) == nil)
    #expect(model.warmup(for: plan.days[3]) == plan.days[3].warmup)
  }
}

extension WarmupSyncTests {
  @Test func rebuiltDayThenConflictRemovesOriginalEntry() async {
    let plan = StudentPlanView(
      cycleID: cycle, weekIndex: 3, startDate: day.date, days: [day])
    let moved = StudentPlanDay(
      id: UUID(), weekNumber: 3, dayOfWeek: 2, date: day.date,
      warmup: routine("新"), exercises: day.exercises)
    let server = WarmupServer(
      [failure(403, "NOT_PLAN_STUDENT"), failure(409, "PLAN_NOT_ACTIVE")],
      fresh: plan.updatingDates { _ in moved })
    let model = TodayWorkoutViewModel(
      plans: server, logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: day.id, studentID: student, preloadedPlan: plan)
    model.showWarmup(for: day)
    model.finishWarmup()
    await model.warmups?.worker?.value
    #expect(await server.requests == [day.id, moved.id])
    #expect(await server.reads == 2)
    #expect(model.warmups?.pendingCount == 0)
    #expect(model.warmup(for: day) == nil)
  }
}

import Foundation
import Testing

@testable import StudentKit

@Suite @MainActor struct SetSyncLogoutTests {
  private let storage = MemorySetSyncStorage()

  private func makeSession(
    pendingSets: Int = 1,
    onLogout: @escaping @MainActor () async -> Void = {
      Issue.record("Ordinary logout would leave consent in place")
    }
  ) throws -> StudentSetSyncSession {
    let queue = try SetSyncQueue(studentID: UUID(), storage: storage) { .planned($0.plannedLog) }
    for _ in 0..<pendingSets {
      try queue.enqueue(dayID: UUID(), trainingDate: .now, draft: SetSyncQueueTests.draft())
    }
    return StudentSetSyncSession(
      queue: queue, plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore()),
      onLogout: onLogout)
  }

  @Test func logoutCountIsInterpolatedInEveryLanguage() {
    let title = StudentStrings.replacing(
      .setSyncLogoutMany, values: ["5"], locale: studentTestLocale)
    #expect(
      title
        == studentCopy(
          "还有 5 组没上传", traditional: "還有 5 組沒上傳", english: "5 sets haven't uploaded yet"))
  }

  @Test func directLogoutRetainsAccountQueue() async throws {
    let student = UUID()
    let storage = MemorySetSyncStorage()
    let queue = try SetSyncQueue(studentID: student, storage: storage) { .planned($0.plannedLog) }
    try queue.enqueue(dayID: UUID(), trainingDate: Date(), draft: SetSyncQueueTests.draft())
    var logouts = 0
    let session = StudentSetSyncSession(
      queue: queue,
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [:])),
      onLogout: { logouts += 1 })
    await session.requestLogout()
    #expect(session.showsLogout)
    #expect(logouts == 0)
    session.logOutNow()
    try await waitForSetSync { logouts > 0 }
    #expect(logouts == 1)
    let restored = try SetSyncQueue(studentID: student, storage: storage) {
      .planned($0.plannedLog)
    }
    #expect(restored.pendingCount == 1)
  }

  @Test func withdrawalWithoutPendingSetsIsImmediate() async throws {
    let session = try makeSession(pendingSets: 0)
    var withdrawals = 0
    await session.requestLogout { withdrawals += 1 }
    #expect(withdrawals == 1)
    #expect(!session.showsLogout)
  }

  @Test func withdrawalWaitsForAllPendingSets() async throws {
    let session = try makeSession(pendingSets: 2)
    defer { session.stop() }
    let queue = session.queue
    var pendingAtWithdrawal: [Int] = []
    await session.requestLogout { pendingAtWithdrawal.append(queue.pendingCount) }
    #expect(pendingAtWithdrawal.isEmpty)
    try #require(session.showsLogout)
    #expect(!session.isUnbinding)
    #expect(queue.pendingSetCount == 2)
    session.uploadThenLogout()
    #expect(session.isUploadingForLogout)
    try await waitForSetSync { !session.showsLogout }
    #expect(pendingAtWithdrawal == [0])
  }

  @Test(arguments: [false, true])
  func directWithdrawalResumesSetsOnlyForTheSameAccount(hostDisappears: Bool) async throws {
    let session = try makeSession()
    var withdrawals = 0
    await session.requestLogout { withdrawals += 1 }
    try #require(session.showsLogout)
    #expect(withdrawals == 0)
    session.logOutNow()
    // Expired credentials can remove the host before the button's task gets a turn.
    if hostDisappears { session.stop() }
    try await waitForSetSync { withdrawals > 0 }
    #expect(withdrawals == 1)
    #expect(!session.showsLogout)

    let other = try SetSyncQueue(studentID: UUID(), storage: storage) { .planned($0.plannedLog) }
    #expect(other.pendingCount == 0)
    let restored = try SetSyncQueue(studentID: session.queue.studentID, storage: storage) {
      .planned($0.plannedLog)
    }
    try #require(restored.pendingCount == 1)
    restored.start()
    defer { restored.stop() }
    try await waitForSetSync { restored.pendingCount == 0 }
  }

  @Test(arguments: [false, true])
  func cancelWithdrawalPreventsEvenALateUploadFromSigningOut(uploadFirst: Bool) async throws {
    let session = try makeSession()
    defer { session.stop() }
    var withdrawals = 0
    await session.requestLogout { withdrawals += 1 }
    try #require(session.showsLogout)
    if uploadFirst { session.uploadThenLogout() }
    session.cancelLogout()
    #expect(!session.showsLogout)
    #expect(!session.isUploadingForLogout)
    #expect(withdrawals == 0)
    session.queue.start()
    try await waitForSetSync { session.queue.pendingCount == 0 }
    #expect(withdrawals == 0)
  }

  @Test(arguments: [false, true])
  func cancelledActionDoesNotCarryOverToNextLogout(cancelWithdrawal: Bool) async throws {
    var logouts = 0
    var withdrawals = 0
    let session = try makeSession { logouts += 1 }
    if cancelWithdrawal {
      await session.requestLogout { withdrawals += 1 }
    } else {
      await session.requestLogout()
    }
    try #require(session.showsLogout)
    session.cancelLogout()
    if cancelWithdrawal {
      await session.requestLogout()
    } else {
      await session.requestLogout { withdrawals += 1 }
    }
    try #require(session.showsLogout)
    #expect(logouts == 0)
    #expect(withdrawals == 0)
    session.logOutNow()
    try await waitForSetSync { logouts + withdrawals > 0 }
    #expect(logouts == (cancelWithdrawal ? 1 : 0))
    #expect(withdrawals == (cancelWithdrawal ? 0 : 1))
  }

  @Test func uploadThenLogoutAndCancel() async throws {
    var available = false
    let queue = try SetSyncQueue(studentID: UUID(), storage: MemorySetSyncStorage()) { record in
      guard available else { throw URLError(.notConnectedToInternet) }
      return .planned(record.plannedLog)
    }
    try queue.enqueue(dayID: UUID(), trainingDate: Date(), draft: SetSyncQueueTests.draft())
    var logouts = 0
    let session = StudentSetSyncSession(
      queue: queue,
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [:])),
      onLogout: { logouts += 1 })
    await session.requestLogout()
    session.uploadThenLogout()
    #expect(session.isUploadingForLogout)
    session.cancelLogout()
    #expect(!session.isUploadingForLogout)
    #expect(!session.showsLogout)
    #expect(logouts == 0)
    available = true
    await session.requestLogout()
    session.uploadThenLogout()
    try await waitForSetSync { logouts == 1 }
    #expect(queue.pendingCount == 0)
  }
}

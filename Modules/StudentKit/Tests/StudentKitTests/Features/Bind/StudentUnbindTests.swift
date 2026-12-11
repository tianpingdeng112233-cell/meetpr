import CoreModels
import Foundation
import RepositoryContracts
import Testing

@testable import StudentKit

@MainActor
@Test func studentUnbindReturnsToEnterCodeSilentlyAfterReload() async throws {
  let suite = UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let accepted = BindFixtures.request(status: .accepted)
  let bind = InMemoryBindRepository(studentId: accepted.studentId, seed: accepted)
  let gate = BindGateViewModel(
    studentId: accepted.studentId, bind: bind,
    stash: UserDefaultsPendingBindCodeStore(suiteName: suite),
    isOnboardingComplete: { true }, firstRunDefaults: defaults)
  await gate.load()
  try await gate.unbind(requestID: accepted.id)
  #expect(gate.state == .needsCode(prefillDisplayName: nil, notice: nil))
  #expect(try await bind.myBindRequest()?.status == .cancelled)
  await gate.refresh()
  #expect(gate.state == .needsCode(prefillDisplayName: nil, notice: nil))
}

@MainActor
@Test(arguments: [false, true])
func studentUnbindWaitsForAllPendingSets(rebound: Bool) async throws {
  let accepted = BindFixtures.request(status: .accepted)
  let suite = UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let bind = InMemoryBindRepository(studentId: accepted.studentId, seed: accepted)
  let gate = BindGateViewModel(
    studentId: accepted.studentId, bind: bind,
    stash: UserDefaultsPendingBindCodeStore(suiteName: suite), isOnboardingComplete: { true },
    firstRunDefaults: defaults)
  await gate.load()

  let queue = try SetSyncQueue(studentID: accepted.studentId, storage: MemorySetSyncStorage()) {
    .planned($0.plannedLog)
  }
  try queue.enqueue(dayID: UUID(), trainingDate: Date(), draft: SetSyncQueueTests.draft())
  let session = StudentSetSyncSession(
    queue: queue, plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore()),
    onLogout: { Issue.record("Unbinding must keep the student signed in") })
  var didFinishUnbind = false
  await session.requestUnbind {
    defer { didFinishUnbind = true }
    do { try await gate.unbind(requestID: accepted.id) } catch { Issue.record(error) }
  }
  #expect(session.showsLogout)
  #expect(queue.pendingCount == 1)
  guard case .bound = gate.state else {
    Issue.record("Binding must survive while sets are waiting")
    return
  }
  let replacement = BindFixtures.request(status: .accepted, id: UUID())
  if rebound {
    await bind.setLatest(replacement)
    await gate.refresh()
  }
  session.uploadThenLogout()
  try await waitForSetSync { didFinishUnbind }
  if rebound {
    #expect(try await bind.myBindRequest() == replacement)
    #expect(gate.state == .bound(replacement))
  } else {
    try await waitForSetSync { gate.state == .needsCode(prefillDisplayName: nil, notice: nil) }
  }
  #expect(queue.pendingCount == 0)
}

/// Ends the binding on the "server" first, then holds the POST reply.
private actor DelayedReplyBindRepository: BindRepository {
  let inner: InMemoryBindRepository
  private var reply: CheckedContinuation<Void, Never>?
  private(set) var serverEnded = false

  init(inner: InMemoryBindRepository) { self.inner = inner }

  func submitBindRequest(code: String, displayName: String) async throws -> BindRequest {
    try await inner.submitBindRequest(code: code, displayName: displayName)
  }
  func myBindRequest() async throws -> BindRequest? { try await inner.myBindRequest() }
  func cancelBindRequest(id: UUID) async throws { try await inner.cancelBindRequest(id: id) }
  func unbind() async throws {
    try await inner.unbind()
    serverEnded = true
    await withCheckedContinuation { reply = $0 }
  }
  func deliverReply() {
    reply?.resume()
    reply = nil
  }
}

@MainActor
@Test func refreshBeforeUnbindReplyStaysSilent() async throws {
  let suite = UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let accepted = BindFixtures.request(status: .accepted)
  let bind = DelayedReplyBindRepository(
    inner: InMemoryBindRepository(studentId: accepted.studentId, seed: accepted))
  let gate = BindGateViewModel(
    studentId: accepted.studentId, bind: bind,
    stash: UserDefaultsPendingBindCodeStore(suiteName: suite),
    isOnboardingComplete: { true }, firstRunDefaults: defaults)
  await gate.load()
  let unbinding = Task { try await gate.unbind(requestID: accepted.id) }
  for _ in 0..<200 where await !bind.serverEnded { await Task.yield() }
  #expect(await bind.serverEnded)
  // Foreground refresh lands before the POST reply and reads the ended binding.
  await gate.refresh()
  #expect(gate.state == .needsCode(prefillDisplayName: nil, notice: nil))
  await bind.deliverReply()
  try await unbinding.value
  #expect(gate.state == .needsCode(prefillDisplayName: nil, notice: nil))
}

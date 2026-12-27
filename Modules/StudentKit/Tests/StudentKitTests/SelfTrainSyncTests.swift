import CoreModels
import Foundation
import Networking
import Testing

@testable import StudentKit

private actor SelfHTTP {
  var online = false
  var writes: [Data] = []
  var conflict: Data?
  func connect(conflict: Data? = nil) {
    online = true
    self.conflict = conflict
  }
  func send(_ request: URLRequest) throws -> APIResponse {
    guard online else { throw URLError(.notConnectedToInternet) }
    if let data = request.httpBody { writes.append(data) }
    if let conflict {
      self.conflict = nil
      return APIResponse(data: conflict, statusCode: 409)
    }
    return APIResponse(data: Data(), statusCode: 204)
  }
}

@MainActor struct SelfTrainSyncTests {
  @Test func offlineRelaunchCoalescesAndRebasesEditingWorkout() async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let fake = SelfHTTP()
    let api = APIClient(transport: { try await fake.send($0) })
    let student = UUID()
    func restore() -> SelfTrainStore {
      SelfTrainStore(student: student, file: file, api: api, token: { "test" })
    }
    let original = restore()
    let samples = SelfTrainContractTests()
    let change = try MeetPRCodec.decoder.decode(SelfChangeDTO.self, from: samples.sample("morning"))
    var workout = try #require(SelfWorkout(change))
    workout.reopen(at: .now)
    workout.revision = 0
    original.start(workout)
    original.update { $0.name = "A" }
    original.update { $0.name = "B" }
    await original.flush()
    original.stop()
    let store = restore()
    defer { store.stop() }
    #expect(store.active?.name == "B")
    #expect(store.pending)
    await fake.connect(conflict: try samples.sample("stale"))
    await store.flush()
    let writes = await fake.writes
    #expect(writes.count == 2)
    let last = try MeetPRCodec.decoder.decode(SelfWorkoutDTO.self, from: try #require(writes.last))
    #expect(last.revision == 8)
    #expect(last.name == "B")
    #expect(!store.pending)
  }
}
extension SelfTrainSyncTests {
  @Test func inviteIsConsumedAndChoiceSurvivesRelaunch() async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.new.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
    await store.refresh()
    #expect(store.choice)
    store.stop()
    let next = SelfTrainStore(
      student: store.student, file: file, api: SelfDemo.client(store.ledger), token: { "demo" })
    defer { next.stop() }
    await next.refresh()
    #expect(next.choice)
    next.goToCoach()
    await next.refresh()
    #expect(!next.choice)
    for _ in 0..<3 {
      next.choose(.independent)
      await next.refresh()
      #expect(next.ledger.mode == .independent)
      #expect(next.ledger.days.count == 2)
      next.choose(.coached)
      await next.refresh()
      #expect(next.ledger.mode == .coached)
      #expect(!next.choice)
    }
  }

  @Test func swapUndoPauseKillFinishUndoAndRepeat() throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.new.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
    store.choose(.independent)
    store.play(seed.days[0])
    let row = try #require(store.active?.sets.first)
    store.update {
      $0.edit(row.id) {
        $0.reps = 3
        $0.weight = 100
      }
    }
    let original = try #require(store.active)
    store.play(seed.days[1])
    #expect(store.active?.id != original.id)
    store.undo()
    #expect(store.active?.sets.first?.reps == 3)
    store.update { $0.check(row.id, at: .now, rest: 120) }
    store.play(seed.days[1])
    #expect(store.active?.id == original.id)
    store.togglePause()
    store.stop()
    let next = SelfTrainStore(
      student: store.student, file: file, api: SelfDemo.client(store.ledger), token: { "demo" })
    defer { next.stop() }
    #expect(next.ledger.mode == .independent)
    #expect(next.active?.pausedAt != nil)
    #expect(next.active?.rest?.setID == row.id)
    next.returnToWorkout()
    #expect(next.finish(all: false) == .confirm(1))
    #expect(next.finish(all: true) == .ready(0))
    let done = try #require(next.ledger.history.first)
    next.repeatLast(done)
    #expect(next.active?.sets.first?.suggested == true)
    #expect(next.finish(all: true) == .ready(1))
    next.undo()
    #expect(next.active?.checked.isEmpty == true)
    #expect(next.finish(all: true) == .ready(1))
    #expect(next.ledger.history.count == 2)
    #expect(next.ledger.csvRows().count == 2)
    #expect(next.ledger.records(.squat).last?.value == 100)
    #expect(next.ledger.estimates().best(.squat, on: done.day) != nil)
  }

  @Test func oldServerHidesModeWithoutLosingHistory() async {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let api = APIClient(transport: { _ in APIResponse(data: Data(), statusCode: 404) })
    let seed = SelfDemo.regular.seed()
    let store = SelfTrainStore(student: UUID(), file: file, api: api, seed: seed, token: { "test" })
    defer { store.stop() }
    await store.refresh()
    #expect(store.ledger.mode == .coached)
    #expect(!store.ledger.available)
    #expect(store.ledger.history == seed.history)
  }
}

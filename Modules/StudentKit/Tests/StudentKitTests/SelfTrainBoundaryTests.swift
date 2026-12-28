import CoreModels
import Foundation
import Networking
import Testing

@testable import StudentKit

@MainActor struct SelfTrainBoundaryTests {
  let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
  private func make(_ seed: SelfLedger, api: APIClient? = nil) -> SelfTrainStore {
    SelfTrainStore(
      student: UUID(), file: folder, api: api ?? SelfDemo.client(seed), seed: seed,
      token: { "test" })
  }
  private func clean(_ store: SelfTrainStore) {
    store.stop()
    try? FileManager.default.removeItem(at: folder)
  }

  @Test func historyProjectsCheckedOnlyAndResumeKeepsLocalExtras() async throws {
    let seed = SelfDemo.new.seed()
    let store = make(seed)
    defer { clean(store) }
    let ids = seed.days[0].exerciseIds
    await store.start(
      SelfWorkout(
        start: .now,
        exercises: [
          SelfMove(id: ids[0]),
          SelfMove(id: ids[1], sets: [SelfSet(reps: 5, completed: .now), SelfSet()]),
        ]))
    #expect(await store.finish(all: true) == .ready(0))
    let finished = try #require(store.ledger.history.first)
    #expect(finished.exercises.map(\.id) == [ids[1]])
    #expect(finished.sets.count == 1)
    let name = SelfStats.name([try #require(seed.catalog[ids[1]])])
    #expect(store.ledger.title(finished) == name)
    #expect(store.ledger.playDays.last?.exerciseIds == [ids[1]])
    await store.reopen(finished)
    #expect(store.active?.sets.count == 3)
    #expect(store.active?.exercises.map(\.id) == ids)
  }

  @Test func statsTotalUsesFirstAndLastSimultaneousValues() throws {
    var seed = SelfDemo.new.seed()
    func log(_ lift: LiftFamily, _ day: String, _ weight: Double) throws {
      let id = try #require(seed.catalog.values.first { $0.mainLiftFamily == lift }?.id)
      let start = SelfClock.date(day) + 43200
      var workout = SelfWorkout(
        start: start,
        exercises: [SelfMove(id: id, sets: [SelfSet(weight: weight, reps: 3, completed: start)])])
      workout.finish(at: start + 100)
      seed.save(workout)
    }
    try log(.squat, "2026-12-01", 100)
    try log(.squat, "2026-12-02", 105)
    try log(.bench, "2026-12-04", 90)
    try log(.deadlift, "2026-12-05", 140)
    try log(.bench, "2026-12-06", 95)
    let data = SelfTrendData(ledger: seed, kind: .e1rm)
    let period = SelfPeriod(
      ledger: seed, selected: "2026-12-01", yearly: false, today: "2026-12-09")
    let total = try #require(period.changes.last)
    #expect(total.first == data.value(nil, on: "2026-12-05"))
    #expect(total.last == data.value(nil, on: "2026-12-06"))
  }

  @Test func manualPRBeforeFourBelongsToPreviousTrainingDay() async {
    let store = make(SelfDemo.new.seed())
    defer { clean(store) }
    let midnight = SelfClock.date("2026-12-26")
    await store.record(.squat, weight: 100, now: midnight - 1800)
    await store.record(.squat, weight: 105, now: midnight + 7200)
    #expect(store.ledger.entries.count == 1)
    #expect(store.ledger.entries.last?.entryDate == "2026-12-25")
    await store.record(.squat, weight: nil, now: midnight + 14400)
    #expect(store.ledger.entries.count == 2)
    #expect(store.ledger.records(.squat).last?.value == nil)
    let plot = SelfTrendData(ledger: store.ledger, kind: .record, today: "2026-12-27").plot(.squat)
    #expect(plot.points.last?.day == "2026-12-26")
    #expect(plot.points.last?.value == 0)
    #expect(plot.positions.last == 0.5)
  }
}

extension SelfTrainBoundaryTests {
  @Test func manualRefreshDoesNotCloseOvernightWorkout() async {
    var seed = SelfDemo.regular.seed()
    let start = Date.now - 90000
    let workout = SelfWorkout(
      start: start, exercises: [SelfMove(id: UUID(), sets: [SelfSet(reps: 2, completed: start)])])
    seed.save(workout)
    let store = make(seed)
    defer { clean(store) }
    await store.refresh()
    #expect(store.active?.id == workout.id)
    await store.refresh(foreground: true)
    #expect(store.active == nil)
    #expect(store.ledger.workouts[workout.id]?.ended == start)
  }

  @Test func acknowledgedActiveIsNotReplacedByNewerRemoteDraft() throws {
    let bytes = try SelfTrainContractTests().sample("morning")
    var data = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    data["finished_at"] = NSNull()
    data["ended_at"] = NSNull()
    let remote = try MeetPRCodec.decoder.decode(
      SelfChangeDTO.self, from: JSONSerialization.data(withJSONObject: data))
    let local = SelfWorkout(start: .distantPast, exercises: [SelfMove(id: UUID())])
    var state = SelfLedger()
    state.save(local)
    state.dirty.removeAll()
    state.merge(remote)
    #expect(state.activeID == local.id)
    #expect(state.history.first?.id == remote.id)
  }

  @Test func lateProfileCannotRestoreDeletedDayOrLosePR() async throws {
    let seed = SelfDemo.new.seed()
    let profile = SelfProfileDTO(
      trainingMode: .coached, needsChoice: false, days: seed.days, prEntries: [], exercises: [])
    let data = try MeetPRCodec.encoder.encode(profile)
    let gate = SelfResponseGate()
    let store = make(seed, api: gate.api(path: "state", data: data))
    defer { clean(store) }
    async let refresh: Void = store.refresh()
    await gate.waitForRead()
    await store.deleteDay(seed.days[0])
    await store.record(.bench, weight: 95)
    await store.flush()
    #expect(!store.pending)
    gate.release()
    await refresh
    #expect(store.ledger.days.count == 1)
    #expect(store.ledger.entries.last?.weightKg == 95)
  }

  @Test func latePageCannotReviveAcknowledgedDeletion() async throws {
    let data = try SelfTrainContractTests().sample("morning")
    let change = try MeetPRCodec.decoder.decode(SelfChangeDTO.self, from: data)
    var seed = SelfLedger()
    let original = try #require(SelfWorkout(change))
    seed.workouts[change.id] = original
    let body = try #require(String(data: data, encoding: .utf8))
    let page = Data(
      ("{\"workouts\":[" + body
        + "],\"next\":1,\"has_more\":false}").utf8)
    let gate = SelfResponseGate()
    let store = make(seed, api: gate.api(path: "workouts", data: page))
    defer { clean(store) }
    async let pull: Void = store.pullHistory()
    await gate.waitForRead()
    await store.commit { $0.discard(change.id) }
    await store.flush()
    #expect(!store.pending)
    gate.release()
    await pull
    #expect(store.ledger.history.isEmpty)
  }
}

private struct SelfResponseGate: Sendable {
  let started = AsyncStream.makeStream(of: Void.self)
  let resumed = AsyncStream.makeStream(of: Void.self)
  func waitForRead() async {
    for await _ in started.stream { return }
  }
  func release() { resumed.continuation.finish() }
  func api(path: String, data: Data) -> APIClient {
    APIClient { request in
      if request.url?.lastPathComponent == path {
        started.continuation.yield(())
        for await _ in resumed.stream { break }
        return APIResponse(data: data, statusCode: 200)
      }
      return APIResponse(data: Data(), statusCode: 204)
    }
  }
}

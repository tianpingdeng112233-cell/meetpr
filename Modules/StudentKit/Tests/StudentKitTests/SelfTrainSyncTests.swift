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
  @Test func retakeSurvivesFinishUndoRelaunchAndResumeButNotRepeat() async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let student = UUID()
    let api = APIClient { _ in throw URLError(.notConnectedToInternet) }
    let store = SelfTrainStore(student: student, file: file, api: api, token: { "test" })
    let row = SelfSet(reps: 5)
    let warmup = SelfSet(reps: 8, warmup: true, completed: .now)
    let move = SelfMove(id: UUID(), sets: [warmup, row])
    let workout = SelfWorkout(start: .now, exercises: [move])
    await store.start(workout)
    #expect(!row.filmed)
    await store.recordVideo(
      "warm", for: .init(student: store.student, workout: workout, set: warmup.id))
    await store.recordVideo(
      "first", for: .init(student: store.student, workout: workout, set: row.id))
    #expect(store.active?.sets.last?.filmed == true)
    await store.recordVideo(
      "retake", for: .init(student: store.student, workout: workout, set: row.id))
    #expect(await store.finish(all: true) == .ready(1))
    await store.undo()
    #expect(store.active?.sets.map(\.videoAssetID) == ["warm", "retake"])
    #expect(await store.finish(all: true) == .ready(1))
    store.stop()
    let next = SelfTrainStore(student: student, file: file, api: api, token: { "test" })
    defer { next.stop() }
    let done = try #require(next.ledger.history.first)
    #expect(done.sets.map(\.videoAssetID) == ["warm", "retake"])
    #expect(next.ledger.repeatWorkout(done, now: .now).sets.allSatisfy { !$0.filmed })
    await next.reopen(done)
    #expect(next.active?.sets.map(\.videoAssetID) == ["warm", "retake"])
  }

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
    await original.start(workout)
    let row = try #require(workout.checked.first)
    await original.recordVideo(
      "private-video", for: .init(student: original.student, workout: workout, set: row.id))
    await original.update { $0.name = "A" }
    await original.update { $0.name = "B" }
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
    #expect(store.active?.checked.first?.videoAssetID == "private-video")
    #expect(writes.allSatisfy { !$0.contains(Data("private-video".utf8)) })
    let rows = store.ledger.csvRows()
    #expect(!rows.isEmpty)
    #expect(rows.allSatisfy { !$0.contains("private-video") })
    #expect(!store.pending)
  }
}
extension SelfTrainSyncTests {
  @Test(arguments: [0.001, 0.0199, 0.12389, 0.5, 0.99999])
  func sameTickVideosStayInOrderAcrossDeferredMerge(fraction: Double) throws {
    let now = Date(timeIntervalSince1970: 1_780_000_000 + fraction)
    let rows = [
      SelfSet(reps: 6), SelfSet(reps: 4, videoAssetID: "second"),
      SelfSet(reps: 2, videoAssetID: "third"),
    ]
    var workout = SelfWorkout(start: now, exercises: [SelfMove(id: UUID(), sets: rows)])
    #expect(workout.complete(at: now, all: true) == .ready(3))
    var ledger = SelfLedger()
    ledger.save(workout)
    workout.revision = 2
    func change(_ workout: SelfWorkout) throws -> SelfChangeDTO {
      let data = try MeetPRCodec.encoder.encode(workout.payload)
      var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
      json["id"] = workout.id.uuidString
      return try MeetPRCodec.decoder.decode(
        SelfChangeDTO.self, from: JSONSerialization.data(withJSONObject: json))
    }
    let first = try change(workout)
    var downloaded = try #require(SelfWorkout(first))
    downloaded.exercises[0].sets[0].videoAssetID = "after-download"
    var other = SelfLedger()
    other.workouts[workout.id] = downloaded
    other.merge(first, conflict: true)
    #expect(other.workout(workout.id)?.sets.first?.videoAssetID == "after-download")
    ledger.merge(first)
    ledger.acknowledge(workout.id, revision: 1)
    let merged = try #require(ledger.workout(workout.id))
    #expect(merged.revision == 2)
    #expect(merged.sets.map(\.videoAssetID) == [nil, "second", "third"])
    // A later pull inserts a different tick one millisecond before the original rows.
    let tick = try #require(first.workout?.exercises.first?.sets.first?.completedAt)
    workout.exercises[0].sets.insert(SelfSet(reps: 1, completed: tick - 0.0005), at: 0)
    workout.revision = 3
    ledger.merge(try change(workout))
    let latest = try #require(ledger.workout(workout.id))
    #expect(latest.checked.first?.completed != tick)
    #expect(latest.sets.map(\.videoAssetID) == [nil, nil, "second", "third"])
    workout.exercises[0].sets = (1...3).map { SelfSet(reps: $0, completed: tick - 0.0005) }
    workout.revision = 4
    ledger.merge(try change(workout))
    let replaced = try #require(ledger.workout(workout.id))
    #expect(replaced.sets.allSatisfy { !$0.filmed })
  }

  @Test(arguments: [false, true])
  func completedVideoFollowsTickAcrossPullAndConflict(conflict: Bool) async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let now = Date.now
    let tick = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down) + 0.12389)
    let move = UUID()
    let checked = SelfSet(reps: 5, completed: tick, videoAssetID: "checked")
    let later = SelfSet(reps: 4, completed: tick + 1, videoAssetID: "later")
    let draft = SelfSet(videoAssetID: "draft")
    var local = SelfWorkout(
      start: now, exercises: [SelfMove(id: move, sets: [checked, draft, later])])
    local.finish(at: now)
    var seed = SelfLedger()
    seed.save(local)
    if !conflict { seed.dirty.removeAll() }
    var remote = local
    remote.revision = 7
    remote.exercises = [
      SelfMove(id: UUID(), sets: [checked]),
      SelfMove(id: move, sets: [later, SelfSet(reps: 6, completed: tick + 0.01), checked]),
    ]
    let encoded = try MeetPRCodec.encoder.encode(remote.payload)
    var body = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    body["id"] = local.id.uuidString
    let stale = try JSONSerialization.data(withJSONObject: ["current": body])
    let page = try JSONSerialization.data(
      withJSONObject: ["workouts": [body], "next": 1, "has_more": false])
    let api = APIClient { request in
      if request.httpMethod == "PUT" { return APIResponse(data: stale, statusCode: 409) }
      return APIResponse(data: page, statusCode: 200)
    }
    let store = SelfTrainStore(student: UUID(), file: file, api: api, seed: seed, token: { "test" })
    defer { store.stop() }
    if conflict { await store.flush() } else { await store.pullHistory() }
    let merged = try #require(store.ledger.workout(local.id))
    #expect(merged.revision == 7)
    #expect(merged.sets.map(\.videoAssetID) == [nil, "later", nil, "checked"])
    await store.reopen(merged)
    #expect(store.active?.sets.map(\.videoAssetID) == ["later", "draft", nil, "checked", nil])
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
    await next.goToCoach()
    await next.refresh()
    #expect(!next.choice)
    for _ in 0..<3 {
      await next.choose(.independent)
      await next.refresh()
      #expect(next.ledger.mode == .independent)
      #expect(next.ledger.days.count == 2)
      await next.choose(.coached)
      await next.refresh()
      #expect(next.ledger.mode == .coached)
      #expect(!next.choice)
    }
  }

  @Test func swapUndoPauseKillFinishUndoAndRepeat() async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.new.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
    await store.choose(.independent)
    await store.play(seed.days[0])
    let row = try #require(store.active?.sets.first)
    await store.update {
      $0.edit(row.id) {
        $0.reps = 3
        $0.weight = 100
      }
    }
    let original = try #require(store.active)
    await store.play(seed.days[1])
    #expect(store.active?.id != original.id)
    await store.undo()
    #expect(store.active?.sets.first?.reps == 3)
    await store.update { $0.check(row.id, at: .now, rest: 120) }
    await store.play(seed.days[1])
    #expect(store.active?.id == original.id)
    await store.togglePause()
    store.stop()
    let next = SelfTrainStore(
      student: store.student, file: file, api: SelfDemo.client(store.ledger), token: { "demo" })
    defer { next.stop() }
    #expect(next.ledger.mode == .independent)
    #expect(next.active?.pausedAt != nil)
    #expect(next.active?.rest?.setID == row.id)
    await next.returnToWorkout()
    #expect(await next.finish(all: false) == .confirm(1))
    #expect(await next.finish(all: true) == .ready(0))
    let done = try #require(next.ledger.history.first)
    await next.repeatLast(done)
    #expect(next.active?.sets.first?.suggested == true)
    #expect(await next.finish(all: true) == .ready(1))
    await next.undo()
    #expect(next.active?.checked.isEmpty == true)
    #expect(await next.finish(all: true) == .ready(1))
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

extension SelfTrainSyncTests {
  @Test func lateVideoUpdatesHistoryResumeAndUndoWithoutSending() async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let store = SelfTrainStore(
      student: UUID(), file: file, api: .shared,
      token: { throw URLError(.notConnectedToInternet) })
    defer { store.stop() }
    let checked = SelfSet(reps: 3, completed: .now)
    let fill = SelfSet(reps: 2)
    let blank = SelfSet()
    let move = SelfMove(id: UUID(), sets: [checked, fill, blank])
    let workout = SelfWorkout(start: .now, exercises: [move])
    await store.start(workout)
    let initial = store.active?.revision
    await store.recordVideo(
      "first", for: .init(student: store.student, workout: workout, set: checked.id))
    #expect(store.active?.revision == initial)
    #expect(await store.finish(all: true) == .ready(1))
    let before = try #require(store.ledger.workout(workout.id))
    let pending = store.ledger.dirty
    await store.recordVideo(
      "replacement", for: .init(student: store.student, workout: workout, set: checked.id))
    await store.recordVideo(
      "unchecked", for: .init(student: store.student, workout: workout, set: blank.id))
    var saved = try #require(try SelfStorage(directory: file).load()?.workout(workout.id))
    #expect(saved.sets.map(\.videoAssetID) == ["replacement", nil])
    #expect(saved.payload == before.payload)
    #expect(store.ledger.dirty == pending)
    saved.reopen(at: .now)
    #expect(saved.sets.map(\.videoAssetID) == ["replacement", nil, "unchecked"])
    await store.undo()
    #expect(store.active?.sets.map(\.videoAssetID) == ["replacement", nil, "unchecked"])
  }
}

extension SelfTrainSyncTests {
  @Test func videoCannotCrossAccountsWorkoutsOrDiscardedResumes() async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let student = UUID()
    let store = SelfTrainStore(
      student: student, file: file, api: .shared,
      token: { throw URLError(.notConnectedToInternet) })
    defer { store.stop() }
    let row = SelfSet(reps: 5, completed: .now, videoAssetID: "original")
    let move = SelfMove(id: UUID(), sets: [row])
    let workout = SelfWorkout(start: .now, exercises: [move])
    await store.start(workout)
    await store.recordVideo("foreign", for: .init(student: UUID(), workout: workout, set: row.id))
    #expect(store.active?.sets.first?.videoAssetID == "original")
    _ = await store.finish(all: true)
    await store.reopen(try #require(store.ledger.history.first))
    let resumed = try #require(store.active)
    await store.discard()
    await store.start(SelfWorkout(start: .now, exercises: [move]))
    await store.recordVideo("late", for: .init(student: student, workout: resumed, set: row.id))
    #expect(store.ledger.workout(workout.id)?.sets.first?.videoAssetID == "original")
    #expect(store.active?.sets.first?.videoAssetID == "original")
    await store.recordVideo("done", for: .init(student: student, workout: workout, set: row.id))
    #expect(store.ledger.workout(workout.id)?.sets.first?.videoAssetID == "done")
    #expect(store.active?.sets.first?.videoAssetID == "original")
  }
}

extension SelfTrainSyncTests {
  @Test func lateVideoSurvivesRemovingASetAndReopeningBeforeCallback() async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let store = SelfTrainStore(
      student: UUID(), file: file, api: .shared,
      token: { throw URLError(.notConnectedToInternet) })
    defer { store.stop() }
    let row = SelfSet(reps: 5, completed: .now)
    let workout = SelfWorkout(start: .now, exercises: [SelfMove(id: UUID(), sets: [row])])
    let target = SelfVideoTarget(student: store.student, workout: workout, set: row.id)
    await store.start(workout)
    await store.update(undo: "delete") { $0.exercises.removeAll() }
    await store.recordVideo("before-undo", for: target)
    await store.undo()
    #expect(store.active?.sets.first?.videoAssetID == "before-undo")
    _ = await store.finish(all: true)
    await store.reopen(try #require(store.ledger.history.first))
    await store.recordVideo("original", for: target)
    #expect(store.active?.sets.first?.videoAssetID == "original")
    await store.discard()
    #expect(store.ledger.workout(workout.id)?.sets.first?.videoAssetID == "original")
    await store.reopen(try #require(store.ledger.history.first))
    _ = await store.finish(all: true)
    await store.recordVideo("late", for: target)
    #expect(store.ledger.workout(workout.id)?.sets.first?.videoAssetID == "late")
  }
}

import CoreModels
import Foundation
import Networking
import Testing

@testable import StudentKit

@MainActor final class SelfTrainStorageTests {
  private let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
  let manager = FileManager.default
  var folder: URL { root.appending(path: "account") }
  var storage: SelfStorage { SelfStorage(directory: folder) }
  var draft: URL { folder.appending(path: "draft.json") }
  lazy var seed = SelfDemo.regular.seed()

  deinit { try? FileManager.default.removeItem(at: root) }

  @Test func typingWithLargeCatalogAndThreeYearsOnlyWritesDraft() async throws {
    let sample = try #require(seed.history.first)
    for index in 0..<1200 {
      let exercise = Exercise(
        id: UUID(), name: "Move \(index)", exerciseType: .accessory, isCompetitionLift: false,
        muscleGroups: [], equipment: [], createdAt: .now)
      seed.catalog[exercise.id] = exercise
    }
    for index in 1...1095 {
      var workout = sample
      workout.id = UUID()
      workout.day = SelfClock.offset(sample.day, by: -index)
      seed.workouts[workout.id] = workout
      workout.id = UUID()
      workout.coached = true
      seed.coached.append(workout)
    }
    let student = UUID()
    let store = SelfTrainStore(
      student: student, file: folder, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
    defer { store.stop() }
    await store.start(SelfWorkout(start: .now, exercises: [SelfMove(id: UUID())]))
    let row = try #require(store.active?.sets.first)
    func files() throws -> [URL: Date] {
      let paths = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
      return try Dictionary(
        uniqueKeysWithValues: paths.map {
          (
            $0,
            try #require(
              $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
          )
        })
    }
    let before = try files()
    #expect(before.count == 4)
    await store.update { $0.edit(row.id) { $0.reps = 7 } }
    let changed = try files().filter { before[$0.key] != $0.value }
    #expect(changed.count == 1)
    let small = try #require(changed.keys.first)
    #expect(try Data(contentsOf: small).count < 8192)
    let restored = SelfTrainStore(
      student: student, file: folder, api: store.api, token: { "demo" })
    #expect(restored.active?.sets.first?.reps == 7)
    #expect(restored.ledger.history.count == seed.history.count)
    #expect(restored.ledger.catalog.count == seed.catalog.count)
  }

  @Test func interruptedPublishPreservesFinishedWorkoutAndOutbox() async throws {
    let store = SelfTrainStore(
      student: UUID(), file: folder, api: .shared, persona: .new, token: { "demo" })
    defer { store.stop() }
    await store.play(store.ledger.days[0])
    let row = try #require(store.active?.sets.first)
    await store.update {
      $0.edit(row.id) { $0.reps = 8 }
      $0.check(row.id, at: .now, rest: 0)
    }
    #expect(await store.finish(all: true) == .ready(0))
    let done = try #require(store.ledger.history.first)
    var resumed = done
    resumed.reopen(at: .now)
    // Force the last (draft) encode to fail after staging the history change.
    resumed.previousPause = .nan
    await store.commit {
      $0.resumedFrom = done
      $0.save(resumed)
    }
    #expect(store.storageError)
    #expect(store.active == nil)
    let next = SelfTrainStore(
      student: store.student, file: folder, api: store.api, token: { "demo" })
    #expect(next.active == nil)
    #expect(next.ledger.history == [done])
    #expect(next.ledger.dirty[done.id] == done.revision)
  }

  @Test func recordLiftIgnoresLocalizedNamesAndRejectsVariants() {
    func identify(
      _ name: String, _ family: LiftFamily, _ stance: CompetitionStance? = nil,
      competition: Bool = true, coach: UUID? = nil
    ) -> LiftFamily? {
      SelfRecord.lift(
        Exercise(
          id: UUID(), name: name, exerciseType: .mainLift, mainLiftFamily: family,
          isCompetitionLift: competition, competitionStance: stance,
          muscleGroups: [], equipment: [], createdByCoachID: coach, createdAt: .now))
    }
    #expect(identify("競技深蹲", .squat) == .squat)
    #expect(identify("Competition Bench", .bench) == .bench)
    #expect(identify("Conventional Deadlift", .deadlift, .conventional) == .deadlift)
    #expect(identify("竞技深蹲", .squat, .lowBar) == nil)
    #expect(identify("竞技卧推", .bench, .highBar) == nil)
    #expect(identify("传统硬拉", .deadlift, .sumo) == nil)
    #expect(identify("传统硬拉", .deadlift) == nil)
    #expect(identify("竞技深蹲", .squat, competition: false) == nil)
    #expect(identify("竞技卧推", .bench, coach: UUID()) == nil)
  }
}

private actor SelfPullCounter {
  var sets = 0
  var pages = 0
  var deletes: Set<UUID> = []

  func reply(_ request: URLRequest) throws -> APIResponse {
    let path = request.url?.lastPathComponent
    if request.httpMethod == "DELETE" {
      deletes.insert(try #require(path.flatMap(UUID.init(uuidString:))))
      return APIResponse(data: Data(), statusCode: 204)
    }
    if path == "sets" { sets += 1 }
    if path == "workouts" { pages += 1 }
    if path == "state" {
      let state = SelfProfileDTO(
        trainingMode: .independent, needsChoice: false, days: [], prEntries: [], exercises: [])
      return APIResponse(data: try MeetPRCodec.encoder.encode(state), statusCode: 200)
    }
    let body = path == "sets" ? #"{"logs":[]}"# : #"{"workouts":[],"has_more":false,"next":0}"#
    return APIResponse(data: Data(body.utf8), statusCode: 200)
  }
}

extension SelfTrainStorageTests {
  @Test func foregroundThrottlesOnlyFullHistoryAndExplicitRefreshBypassesIt() async {
    let counter = SelfPullCounter()
    let api = APIClient(transport: { try await counter.reply($0) })
    let store = SelfTrainStore(student: UUID(), file: folder, api: api, token: { "test" })
    defer { store.stop() }
    let start = Date.now
    await store.refresh(now: start)
    await store.refresh(foreground: true, now: start + 599)
    #expect(await counter.sets == 1)
    #expect(await counter.pages == 2)
    await store.refresh(foreground: true, now: start + 600)
    #expect(await counter.sets == 2)
    await store.refresh(now: start + 601)
    #expect(await counter.sets == 3)
    #expect(await counter.pages == 4)
  }
}

extension SelfTrainStorageTests {
  func write() throws {
    seed.cursor = 91
    try storage.write(&seed, replacing: nil)
  }

  func damage(_ key: String) throws {
    var json = try #require(
      JSONSerialization.jsonObject(with: Data(contentsOf: draft)) as? [String: Any])
    json[key] = "bad"
    try JSONSerialization.data(withJSONObject: json).write(to: draft)
  }

  func offline() -> SelfTrainStore {
    SelfTrainStore(
      launching: UUID(), file: folder, api: .shared, token: { throw URLError(.timedOut) })
  }

  func recover() async throws -> SelfLedger {
    let files = try manager.contentsOfDirectory(atPath: folder.path)
    let before = try files.map { try Data(contentsOf: folder.appending(path: $0)) }
    let store = offline()
    defer { store.stop() }
    #expect(await store.loadDetails())
    #expect(store.toast == selfText("storage.failed"))
    let siblings = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
    #expect(siblings.count == 2)
    if let backup = siblings.first(where: { $0.lastPathComponent != "account" }) {
      #expect(try files.map { try Data(contentsOf: backup.appending(path: $0)) } == before)
    }
    let saved = try #require(try storage.load())
    #expect(saved.cursor == 0 && saved.deletions.isEmpty && saved.coached.isEmpty)
    #expect(saved.catalog.isEmpty)
    return saved
  }

  @Test func missingBodiesPullInsteadOfDeleting() async throws {
    let id = UUID()
    seed.dirty = [id: 6, UUID(): 5]
    seed.deletions[id] = 4
    seed.dirtyDays = [UUID()]
    let workout = try #require(seed.workouts.keys.first)
    seed.discard(workout)
    let day = SelfDemo.new.seed().days[0]
    seed.days = [day]
    try write()
    let store = offline()
    try #require(await store.loadDetails())
    await store.deleteDay(day)
    store.stop()
    try await verifyPull(deletes: [workout, day.id])
    let saved = try #require(try storage.load())
    #expect(saved.dirty.isEmpty && saved.dirtyDays.isEmpty && saved.deletions[id] == nil)
  }

  func verifyPull(deletes: Set<UUID> = []) async throws {
    let page = try SelfTrainContractTests().sample("twoWorkouts")
    let expected = try MeetPRCodec.decoder.decode(SelfPageDTO.self, from: page)
    let counter = SelfPullCounter()
    let api = APIClient { request in
      if let url = request.url, url.lastPathComponent == "workouts" {
        #expect(url.query?.contains("after=0") == true)
        return APIResponse(data: page, statusCode: 200)
      }
      return try await counter.reply(request)
    }
    let online = SelfTrainStore(launching: UUID(), file: folder, api: api, token: { "test" })
    defer { online.stop() }
    await online.refresh(launch: true)
    #expect(await counter.deletes == deletes)
    #expect(online.ledger.cursor == expected.next)
    #expect(expected.workouts.allSatisfy { online.ledger.workout($0.id) != nil })
  }

  @Test(arguments: ["draft", "history", "coached", "catalog"])
  func damageOrMissingShardPullsFromZero(part: String) async throws {
    seed.save(SelfWorkout(start: .now, exercises: [SelfMove(id: UUID())]))
    try write()
    if part == "draft" {
      try Data("broken".utf8).write(to: draft)
    } else {
      try manager.removeItem(at: folder.appending(path: part + "-1.json"))
    }
    let saved = try await recover()
    #expect(saved.workouts.count == (part == "history" ? 0 : seed.workouts.count))
    #expect(saved.activeID == (part == "draft" ? nil : seed.activeID))
    #expect(saved.dirty.isEmpty == (part == "draft"))
    try await verifyPull()
  }

  @Test func bothSlotsRescueIndividualWorkoutsAndOnlyMatchingWrites() async throws {
    var good = try #require(seed.workouts.values.first)
    let bad = UUID()
    seed.dirty = [good.id: 7, bad: 8]
    seed.deletions[bad] = 8
    seed.days = SelfDemo.new.seed().days
    seed.dirtyDays = [seed.days[0].id]
    seed.dirtyEntries = [UUID()]
    seed.modePending = true
    try write()
    good.revision = 7
    good.exercises[0].sets[0].videoAssetID = "offline"
    let bytes = try JSONEncoder().encode([good.id: good])
    var pairs = try #require(JSONSerialization.jsonObject(with: bytes) as? [Any])
    pairs += [bad.uuidString, ["id": "bad"]]
    try JSONSerialization.data(withJSONObject: pairs).write(
      to: folder.appending(path: "history-0.json"))
    try damage("entries")
    let saved = try await recover()
    #expect(saved.workouts.count == seed.workouts.count)
    #expect(saved.workout(good.id)?.sets.first?.videoAssetID == "offline")
    #expect(saved.dirty == [good.id: 7])
    #expect(saved.modePending && saved.everSelf == true && saved.dirtyDays == seed.dirtyDays)
    #expect(saved.entries.isEmpty && saved.dirtyEntries.isEmpty)
  }

  @Test(arguments: ["active", "resumedFrom", "days", "dirty"])
  func continuationKeepsBestReadableBody(field: String) async throws {
    let original = try #require(seed.workouts.values.first)
    seed.resumedFrom = original
    var resumed = original
    resumed.reopen(at: .now)
    seed.save(resumed)
    seed.dirtyDays = [UUID()]
    try write()
    try damage(field)
    let saved = try await recover()
    let value = try #require(saved.workout(original.id))
    #expect(value.sets.count == original.sets.count)
    #expect(saved.activeID == (["active", "resumedFrom"].contains(field) ? nil : original.id))
    #expect(saved.dirty.isEmpty == (field == "active" || field == "dirty"))
    if field == "resumedFrom" { #expect(value.finished == original.lastTick) }
    if field == "days" { #expect(saved.dirtyDays.isEmpty && saved.resumedFrom != nil) }
  }

  @Test func missingOriginalCannotTurnDiscardIntoDelete() async throws {
    var resumed = try #require(seed.workouts.values.first)
    resumed.reopen(at: .now)
    seed.save(resumed)
    try write()
    let store = offline()
    defer { store.stop() }
    #expect(await store.loadDetails())
    await store.discard()
    #expect(store.ledger.workout(resumed.id)?.finished == resumed.lastTick)
    #expect(try storage.load()?.deletions.isEmpty == true)
    #expect(try manager.contentsOfDirectory(atPath: root.path).count == 1)
  }

  @Test(arguments: ["draft.json", "history-1.json"])
  func readIOErrorBlocksWritesUntilRetry(name: String) async throws {
    try write()
    let file = folder.appending(path: name)
    let held = folder.appending(path: "held")
    try manager.moveItem(at: file, to: held)
    try manager.createDirectory(at: file, withIntermediateDirectories: false)
    let store = offline()
    defer { store.stop() }
    await store.refresh(launch: true)
    #expect(store.storageError)
    #expect(await !store.commit { $0.mode = .coached })
    #expect(try manager.contentsOfDirectory(atPath: root.path).count == 1)
    try manager.removeItem(at: file)
    try manager.moveItem(at: held, to: file)
    await store.refresh(foreground: true)
    #expect(!store.storageError && store.ledger.cursor == 91)
    #expect(store.ledger.mode == .independent && store.ledger.workouts == seed.workouts)
  }

  @Test(arguments: ["foreground", "finish", "stop", "undoDelete", "undoFinish"])
  func localVideoRetriesAfterWriteFailure(next: String) async throws {
    let row = SelfSet(reps: 3, completed: .now, videoAssetID: "old")
    let rows = next.hasPrefix("undo") ? [row, SelfSet(reps: 4)] : [row]
    seed.save(SelfWorkout(start: .now, exercises: [SelfMove(id: UUID(), sets: rows)]))
    try write()
    let store = offline()
    defer { store.stop() }
    try #require(await store.loadDetails())
    let workout = try #require(store.active)
    let target = SelfVideoTarget(student: store.student, workout: workout, set: row.id)
    try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
    await store.recordVideo("new", for: target)
    #expect(store.storageError)
    try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    if next.hasPrefix("undo") {
      if next == "undoFinish" {
        #expect(await store.finish(all: true) == .ready(1))
      } else {
        await store.update(undo: "delete") { $0.exercises[0].sets.removeLast() }
      }
      await store.undo()
      #expect(store.active?.sets.count == 2)
    } else if next == "finish" {
      #expect(await store.finish(all: true) == .ready(0))
    } else {
      if next == "stop" {
        store.stop()
        store.stopped = false
      }
      await store.refresh(foreground: true)
    }
    let saved = try #require(try storage.load()?.workout(workout.id))
    #expect(saved.sets.first?.videoAssetID == (next == "stop" ? "old" : "new"))
  }

  @Test func failedBackupLeavesOriginalForRetry() async throws {
    try write()
    let broken = folder.appending(path: "history-1.json")
    try Data("broken".utf8).write(to: broken)
    let before = try Data(contentsOf: draft)
    try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
    defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
    let store = offline()
    defer { store.stop() }
    await store.refresh(launch: true)
    #expect(store.storageError)
    #expect(try Data(contentsOf: draft) == before)
    #expect(try Data(contentsOf: broken) == Data("broken".utf8))
    #expect(try manager.contentsOfDirectory(atPath: folder.path).count == 4)
  }
}

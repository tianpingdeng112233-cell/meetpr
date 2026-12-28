import CoreModels
import Foundation
import Networking
import Testing

@testable import StudentKit

@MainActor struct SelfTrainStorageTests {
  @Test func typingWithLargeCatalogAndThreeYearsOnlyWritesDraft() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let manager = FileManager.default
    defer { try? manager.removeItem(at: folder) }
    var seed = SelfDemo.regular.seed()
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
}

extension SelfTrainStorageTests {
  @Test func interruptedPublishPreservesFinishedWorkoutAndOutbox() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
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
}

extension SelfTrainStorageTests {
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

  func reply(_ request: URLRequest) throws -> APIResponse {
    let path = request.url?.lastPathComponent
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
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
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
  @Test(arguments: ["draft", "active", "history", "coached"])
  func damagedFileIsBackedUpAndHistoryRestartsAtZero(part: String) async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let manager = FileManager.default
    defer { try? manager.removeItem(at: folder) }
    let storage = SelfStorage(directory: folder)
    var seed = SelfDemo.regular.seed()
    seed.cursor = 91
    seed.save(SelfWorkout(start: .now, exercises: [SelfMove(id: UUID())]))
    let pending = try #require(seed.workouts.values.first)
    seed.dirty[pending.id] = pending.revision
    try storage.write(&seed, replacing: nil)
    let draft = folder.appending(path: "draft.json")
    let shard = part == "history" || part == "coached"
    let url = shard ? folder.appending(path: part + "-1.json") : draft
    var bad = Data("broken".utf8)
    if part == "active" {
      var json = try #require(
        JSONSerialization.jsonObject(with: Data(contentsOf: draft)) as? [String: Any])
      json["active"] = ["id": "broken"]
      bad = try JSONSerialization.data(withJSONObject: json)
    }
    try bad.write(to: url)
    let student = UUID()
    let offline = SelfTrainStore(
      launching: student, file: folder, api: .shared,
      token: { throw URLError(.notConnectedToInternet) })
    await offline.refresh(launch: true)
    #expect(offline.toast == selfText("storage.failed"))
    #expect(offline.loadedDetails)
    offline.stop()
    let files = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    let backups = try files.filter { try Data(contentsOf: $0) == bad && $0 != url }
    #expect(backups.count == 1)
    let repaired = try #require(try storage.load())
    #expect(repaired.cursor == 0)
    #expect(repaired.catalog.count == seed.catalog.count)
    #expect(repaired.workouts.count == (part == "history" ? 0 : seed.workouts.count))
    #expect(repaired.coached.count == (part == "coached" ? 0 : seed.coached.count))
    #expect(repaired.activeID == (shard ? seed.activeID : nil))
    #expect(repaired.dirty.keys.allSatisfy { repaired.workout($0) != nil })
    if part == "active" { #expect(repaired.dirty[pending.id] == pending.revision) }
    try await verifyPull(folder, student: student)
  }

  private func verifyPull(_ folder: URL, student: UUID) async throws {
    let page = try SelfTrainContractTests().sample("twoWorkouts")
    let expected = try MeetPRCodec.decoder.decode(SelfPageDTO.self, from: page)
    let counter = SelfPullCounter()
    let api = APIClient { request in
      if let url = request.url, url.lastPathComponent == "workouts" {
        #expect(url.query?.contains("after=0") == true)
        return APIResponse(data: page, statusCode: 200)
      }
      #expect(request.httpMethod != "DELETE")
      return try await counter.reply(request)
    }
    let online = SelfTrainStore(launching: student, file: folder, api: api, token: { "test" })
    defer { online.stop() }
    await online.refresh(launch: true)
    #expect(online.ledger.cursor == expected.next)
    #expect(expected.workouts.allSatisfy { online.ledger.workout($0.id) != nil })
  }
}

extension SelfTrainStorageTests {
  @Test(arguments: ["draft.json", "history-1.json"])
  func readIOErrorBlocksWritesUntilRetry(name: String) async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let manager = FileManager.default
    defer { try? manager.removeItem(at: folder) }
    let storage = SelfStorage(directory: folder)
    var seed = SelfDemo.regular.seed()
    seed.cursor = 91
    try storage.write(&seed, replacing: nil)
    let file = folder.appending(path: name)
    let held = folder.appending(path: "held")
    try manager.moveItem(at: file, to: held)
    try manager.createDirectory(at: file, withIntermediateDirectories: false)
    let store = SelfTrainStore(
      launching: UUID(), file: folder, api: .shared, token: { throw URLError(.timedOut) })
    defer { store.stop() }
    await store.refresh(launch: true)
    #expect(store.storageError)
    #expect(await !store.commit { $0.mode = .coached })
    #expect(try manager.contentsOfDirectory(atPath: folder.path).count == 5)
    try manager.removeItem(at: file)
    try manager.moveItem(at: held, to: file)
    await store.refresh(foreground: true)
    #expect(!store.storageError)
    #expect(store.ledger.cursor == 91)
    #expect(store.ledger.mode == .independent)
    #expect(store.ledger.workouts.count == seed.workouts.count)
  }

  @Test func failedResetLeavesCorruptFileAndCursorForNextLaunch() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let manager = FileManager.default
    defer { try? manager.removeItem(at: folder) }
    let storage = SelfStorage(directory: folder)
    var seed = SelfDemo.regular.seed()
    seed.cursor = 91
    try storage.write(&seed, replacing: nil)
    let broken = folder.appending(path: "history-1.json")
    let bad = Data("broken".utf8)
    try bad.write(to: broken)
    let draft = folder.appending(path: "draft.json")
    let before = try Data(contentsOf: draft)
    try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
    defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
    let store = SelfTrainStore(
      launching: UUID(), file: folder, api: .shared, token: { throw URLError(.timedOut) })
    defer { store.stop() }
    await store.refresh(launch: true)
    #expect(store.storageError)
    #expect(try Data(contentsOf: draft) == before)
    #expect(try Data(contentsOf: broken) == bad)
    #expect(try manager.contentsOfDirectory(atPath: folder.path).count == 4)
  }
}

extension SelfTrainStorageTests {
  @Test(arguments: ["coached", "history", "profile"])
  func repairKeepsRealDeletesAndDropsBrokenWrites(part: String) async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let storage = SelfStorage(directory: folder)
    var seed = SelfDemo.regular.seed()
    let deleted = try #require(seed.workouts.values.first)
    seed.discard(deleted.id)
    seed.days = SelfDemo.new.seed().days
    seed.dirtyDays = [try #require(seed.days.first).id]
    seed.dirtyEntries = [UUID()]
    seed.modePending = true
    try storage.write(&seed, replacing: nil)
    if part == "profile" {
      let draft = folder.appending(path: "draft.json")
      var json = try #require(
        JSONSerialization.jsonObject(with: Data(contentsOf: draft)) as? [String: Any])
      for key in ["mode", "days", "entries"] { json[key] = "bad" }
      try JSONSerialization.data(withJSONObject: json).write(to: draft)
    } else {
      try Data("broken".utf8).write(to: folder.appending(path: part + "-1.json"))
    }
    let store = SelfTrainStore(
      launching: UUID(), file: folder, api: .shared, token: { throw URLError(.timedOut) })
    defer { store.stop() }
    await store.refresh(launch: true)
    let saved = try #require(try storage.load())
    #expect(saved.dirty[deleted.id] == deleted.revision + 1)
    if part == "profile" {
      #expect(saved.dirtyDays.isEmpty)
      #expect(saved.dirtyEntries.isEmpty)
      #expect(!saved.modePending)
    }
  }
}

extension SelfTrainStorageTests {
  @Test func damagedContinuationRetainsReadableOriginal() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let storage = SelfStorage(directory: folder)
    var seed = SelfDemo.regular.seed()
    let original = try #require(seed.workouts.values.first)
    seed.resumedFrom = original
    var resumed = original
    resumed.reopen(at: .now)
    seed.save(resumed)
    try storage.write(&seed, replacing: nil)
    let draft = folder.appending(path: "draft.json")
    var json = try #require(
      JSONSerialization.jsonObject(with: Data(contentsOf: draft)) as? [String: Any])
    json["active"] = "bad"
    try JSONSerialization.data(withJSONObject: json).write(to: draft)
    let store = SelfTrainStore(
      launching: UUID(), file: folder, api: .shared, token: { throw URLError(.timedOut) })
    defer { store.stop() }
    await store.refresh(launch: true)
    #expect(store.active == nil)
    #expect(store.ledger.workout(original.id)?.sets.count == original.sets.count)
    #expect(store.ledger.dirty[original.id] == nil)
    #expect(try storage.load()?.workout(original.id)?.sets.count == original.sets.count)
  }
}

extension SelfTrainStorageTests {
  @Test func damagedManifestAfterInterruptedWritePreservesBothHistoryFiles() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let manager = FileManager.default
    defer { try? manager.removeItem(at: folder) }
    let storage = SelfStorage(directory: folder)
    var seed = SelfDemo.regular.seed()
    try storage.write(&seed, replacing: nil)
    let old = try Data(contentsOf: folder.appending(path: "history-1.json"))
    let staged = try JSONEncoder().encode([UUID: SelfWorkout]())
    try staged.write(to: folder.appending(path: "history-0.json"))
    try Data("broken".utf8).write(to: folder.appending(path: "draft.json"))
    let student = UUID()
    try await verifyPull(folder, student: student)
    let urls = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    let backups = try urls.filter { $0.lastPathComponent.hasPrefix("history-") }
      .map { try Data(contentsOf: $0) }
    #expect(backups.contains(old))
    #expect(backups.contains(staged))
  }
}

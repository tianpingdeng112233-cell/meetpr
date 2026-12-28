import CoreModels
import Foundation
import Networking
import Testing

@testable import StudentKit

extension SelfTrainStorageTests {
  @Test func offlineReflectionSurvivesCatalogDamage() async throws {
    try write()
    let workout = try #require(seed.workouts.values.first)
    let store = offline()
    try #require(await store.loadDetails())
    await store.reflect(workout.id, field: \.goal, value: "pause")
    store.stop()
    try manager.removeItem(at: folder.appending(path: "catalog-1.json"))
    let saved = try await recover()
    #expect(saved.workouts[workout.id]?.reflection.goal == "pause")
    #expect(saved.workouts[workout.id]?.revision == workout.revision + 1)
    #expect(saved.dirty[workout.id] == workout.revision + 1)
  }
}

extension SelfTrainStorageTests {
  @Test func malformedRowsKeepOtherOfflineEdits() async throws {
    seed.days = SelfDemo.new.seed().days
    seed.entries = [LiftFamily.squat, .bench].map {
      SelfPRDTO(id: UUID(), lift: $0, entryDate: "2026-12-25", weightKg: 100, recordedAt: .now)
    }
    seed.dirtyEntries = Set(seed.entries.map(\.id))
    seed.dirtyDays = Set(seed.days.map(\.id))
    try write()
    var json = try #require(
      JSONSerialization.jsonObject(with: Data(contentsOf: draft)) as? [String: Any])
    for key in ["days", "entries"] {
      var rows = try #require(json[key] as? [Any])
      rows[0] = ["id": "bad"]
      json[key] = rows
    }
    try JSONSerialization.data(withJSONObject: json).write(to: draft)
    let saved = try await recover()
    #expect(saved.days == [seed.days[1]])
    #expect(saved.entries == [seed.entries[1]])
    #expect(saved.dirtyDays == [seed.days[1].id])
    #expect(saved.dirtyEntries == [seed.entries[1].id])
  }
}

extension SelfTrainStorageTests {
  @Test func missingDraftRestoresHistoryAndAllowsEntry() async throws {
    try write()
    try manager.removeItem(at: draft)
    let saved = try await recover()
    #expect(saved.workouts == seed.workouts)
    let store = offline()
    defer { store.stop() }
    await store.choose(.independent)
    #expect(store.ledger.mode == .independent && !store.storageError)
  }
}

extension SelfTrainStorageTests {
  @Test(arguments: [false, true])
  func emptyOrphanOnlyPullsOriginal(rebuild: Bool) async throws {
    var resumed = try #require(seed.workouts.values.first)
    resumed.reopen(at: .now)
    resumed.exercises = [SelfMove(id: UUID(), sets: [SelfSet(reps: 5)])]
    seed.save(resumed)
    try write()
    if rebuild { try damage("resumedFrom") }
    let store = offline()
    defer { store.stop() }
    try #require(await store.loadDetails())
    let saved = try #require(try storage.load())
    #expect(saved.active == nil && saved.workouts[resumed.id] == nil)
    #expect(saved.dirty.isEmpty && saved.cursor == 0)
    try await verifyPull()
  }
}

extension SelfTrainStorageTests {
  @Test(arguments: [true, false])
  func missingActiveRestoresOriginal(pending: Bool) async throws {
    let original = try #require(seed.workouts.values.first)
    seed.workouts[original.id] = nil
    seed.resumedFrom = original
    if pending { seed.dirty[original.id] = original.revision + 1 }
    try write()
    let store = offline()
    defer { store.stop() }
    try #require(await store.loadDetails())
    let saved = try #require(try storage.load())
    #expect(saved.workouts[original.id] == original)
    #expect(saved.resumedFrom == nil)
    #expect(saved.dirty[original.id] == (pending ? original.revision : nil))
  }
}

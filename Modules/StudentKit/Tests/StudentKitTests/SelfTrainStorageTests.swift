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

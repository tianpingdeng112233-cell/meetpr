import CoreModels
import Foundation
import Networking
import Testing

@testable import StudentKit

@MainActor struct SelfTrainRecoveryTests {}
extension SelfTrainRecoveryTests {
  @Test func undoAfterAcknowledgedReplacementAdvancesPastTombstone() async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.new.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
    defer { store.stop() }
    await store.play(seed.days[0])
    let workout = try #require(store.active)
    await store.play(seed.days[1])
    let tombstone = try #require(store.ledger.dirty[workout.id])
    await store.flush()
    #expect(store.ledger.dirty[workout.id] == nil)
    await store.undo()
    #expect(store.active?.revision == tombstone + 1)
  }

  @Test func backfillFailureAndAutomaticClose() async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.new.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
    defer { store.stop() }
    let today = SelfClock.day(.now)
    let yesterday = SelfClock.offset(today, by: -1)
    await store.play(seed.days[0], past: SelfClock.offset(today, by: 1))
    #expect(store.active == nil)
    await store.play(seed.days[0], past: yesterday)
    let row = try #require(store.active?.sets.first)
    await store.update {
      $0.edit(row.id) {
        $0.weight = 165
        $0.reps = 0
      }
      $0.check(row.id, at: .now, rest: 120)
    }
    #expect(store.active?.rest == nil)
    await store.closeIfNeeded(at: .now + 86400)
    let completed = try #require(store.ledger.history.first)
    #expect(completed.day == yesterday)
    #expect(completed.minutes == nil)
    #expect(completed.ended == completed.lastTick)
    #expect(store.rewardID == nil)
    #expect(completed.checked.first?.failed == true)
    #expect(store.ledger.records(.squat).isEmpty)
    #expect(store.ledger.estimates().best(.squat, on: yesterday) == nil)
    await store.repeatLast(completed)
    #expect(store.active?.sets.first?.weight == 165)
    #expect(store.active?.sets.first?.reps == nil)
    await store.closeIfNeeded(at: .now + 86400)
    #expect(store.active == nil)
    #expect(store.ledger.history.count == 1)
  }

  @Test func manualPRCoalescesAndClearRemovesValue() async {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.regular.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
    defer { store.stop() }
    await store.record(.squat, weight: 165)
    await store.record(.squat, weight: 180)
    #expect(store.ledger.entries.count == 1)
    #expect(store.ledger.records(.squat).last?.value == 180)
    await store.record(.squat, weight: nil)
    #expect(store.ledger.entries.count == 1)
    #expect(store.ledger.records(.squat).last?.value == nil)
  }

  @Test func closedConflictAndServerTombstoneWin() throws {
    let samples = SelfTrainContractTests()
    var ledger = SelfLedger()
    let morning = try MeetPRCodec.decoder.decode(
      SelfChangeDTO.self, from: samples.sample("morning"))
    let stale = try MeetPRCodec.decoder.decode(SelfConflictDTO.self, from: samples.sample("stale"))
    ledger.save(try #require(SelfWorkout(morning)))
    ledger.merge(stale.current, conflict: true)
    #expect(ledger.dirty.isEmpty)
    #expect(ledger.workouts[morning.id]?.revision == stale.current.revision)
    let page = try MeetPRCodec.decoder.decode(SelfPageDTO.self, from: samples.sample("tombstone"))
    let deletion = try #require(page.workouts.first)
    ledger.merge(deletion)
    #expect(ledger.workouts[deletion.id] == nil)
  }
}
extension SelfTrainRecoveryTests {
  @Test func stanceAndGeneratedTitleAndBodyweight() throws {
    var ledger = SelfLedger()
    let squat = Exercise(
      id: UUID(), name: "高杠深蹲", nameEn: "High Bar Squat", exerciseType: .mainLift,
      mainLiftFamily: .squat, isCompetitionLift: false, competitionStance: .highBar,
      muscleGroups: [], equipment: [], createdAt: .now)
    ledger.catalog[squat.id] = squat
    let row = SelfSet(weight: 100, reps: 3, completed: .now)
    var workout = SelfWorkout(start: .now, exercises: [SelfMove(id: squat.id, sets: [row])])
    workout.finish(at: .now)
    ledger.save(workout)
    #expect(ledger.estimates().best(.squat, on: workout.day) != nil)
    let day = SelfDayDTO(
      id: workout.id, name: "Squat & Bench Day", position: 0, exerciseIds: [squat.id])
    #expect(ledger.workout(day: day, now: .now).payload.name == day.name)
    let sets = [SelfSet(reps: 8, completed: .now), SelfSet(reps: 6, completed: .now)]
    #expect(SelfStats.summary(sets, language: .simplifiedChinese).contains("自重"))
  }

  @Test func concurrentRemoteWorkoutKeepsLocalDraftAndVisibleSets() throws {
    let samples = SelfTrainContractTests()
    var data = try #require(
      JSONSerialization.jsonObject(with: samples.sample("morning")) as? [String: Any])
    data["finished_at"] = NSNull()
    data["ended_at"] = NSNull()
    let remote = try MeetPRCodec.decoder.decode(
      SelfChangeDTO.self, from: JSONSerialization.data(withJSONObject: data))
    var ledger = SelfLedger()
    let local = SelfWorkout(
      start: .now, exercises: [SelfMove(id: UUID(), sets: [SelfSet(reps: 2, completed: .now)])])
    ledger.save(local)
    ledger.merge(remote)
    #expect(ledger.activeID == local.id)
    #expect(ledger.history.first?.id == remote.id)
    #expect(ledger.dirty[remote.id] == nil)
  }

  @Test func catalogFeedbackUsesNewCategory() async {
    let model = FeedbackViewModel()
    model.category = .catalog
    model.message = "Missing lift"
    await model.submit { draft in
      #expect(draft.category == "catalog")
      #expect(draft.message == "Missing lift")
    }
    #expect(model.state == .sent)
  }
}
private actor RejectionServer {
  let rejected: UUID
  let code: Int
  var attempted: [String] = []
  init(id: UUID, code: Int) {
    rejected = id
    self.code = code
  }
  func reply(_ request: URLRequest) -> APIResponse {
    let path = request.url?.lastPathComponent ?? ""
    attempted.append(path)
    return APIResponse(data: Data(), statusCode: path == rejected.uuidString ? code : 204)
  }
}
extension SelfTrainRecoveryTests {
  @Test(arguments: [400, 404, 422])
  func permanentRejectionSkipsUntilEditOrRelaunch(_ status: Int) async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    var initial = SelfDemo.new.seed()
    let first = initial.workout(day: initial.days[0], now: .now)
    initial.save(first)
    var second = initial.workout(day: initial.days[1], now: .now)
    second.exercises[0].sets[0].reps = 4
    _ = second.complete(at: .now, all: true)
    initial.save(second)
    let server = RejectionServer(id: first.id, code: status)
    let api = APIClient(transport: { await server.reply($0) })
    let store = SelfTrainStore(
      student: UUID(), file: file, api: api, seed: initial, token: { "test" })
    await store.flush()
    await store.flush()
    #expect(await server.attempted.count == 2)
    #expect(store.scheduled == nil)
    #expect(!store.retryable)
    #expect(store.ledger.dirty.keys.sorted() == [first.id])
    await store.update { $0.name = "Edited" }
    await store.flush()
    #expect(await server.attempted.count == 3)
    store.stop()
    let next = SelfTrainStore(student: store.student, file: file, api: api, token: { "test" })
    defer { next.stop() }
    await next.flush()
    #expect(await server.attempted.count == 4)
    #expect(next.active?.name == "Edited")
  }

  @Test func discardResumeRestoresFinishedWorkoutAfterRelaunch() async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let store = SelfTrainStore(
      student: UUID(), file: file, api: .shared, persona: .new, token: { "demo" })
    await store.play(store.ledger.days[0])
    await store.update { $0.exercises[0].sets[0].reps = 6 }
    #expect(await store.finish(all: true) == .ready(1))
    let original = try #require(store.ledger.history.first)
    await store.reopen(original)
    await store.update {
      $0.name = "Edited"
      $0.exercises[0].sets[0].reps = 8
    }
    store.stop()
    let next = SelfTrainStore(
      student: store.student, file: file, api: .shared, persona: .new, token: { "demo" })
    defer { next.stop() }
    #expect(next.ledger.resumedFrom?.id == original.id)
    let revision = try #require(next.active?.revision)
    await next.discard()
    #expect(next.active == nil)
    #expect(!next.undoable)
    let restored = try #require(next.ledger.history.first)
    #expect(restored.id == original.id)
    #expect(restored.name == original.name)
    #expect(restored.exercises == original.exercises)
    #expect(restored.revision > revision)
    #expect(next.ledger.dirty[restored.id] == restored.revision)
  }
}

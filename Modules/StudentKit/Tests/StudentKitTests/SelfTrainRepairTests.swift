import CoreModels
import Foundation
import Networking
import Testing

@testable import StudentKit

@MainActor struct SelfTrainRepairTests {
  private let file = URL.temporaryDirectory.appending(path: UUID().uuidString)

  @Test func swapAfterFailedEditRestoresVisibleReps() async throws {
    let manager = FileManager.default
    defer { try? manager.removeItem(at: file) }
    let store = SelfTrainStore(student: UUID(), file: file, api: .shared, token: { "test" })
    defer { store.stop() }
    let row = SelfSet(reps: 5)
    await store.start(SelfWorkout(start: .now, exercises: [SelfMove(id: UUID(), sets: [row])]))
    let draft = file.appending(path: "draft.json")
    let backup = file.appending(path: "backup")
    try manager.moveItem(at: draft, to: backup)
    try manager.createDirectory(at: draft, withIntermediateDirectories: false)
    await store.update { $0.input("7", cell: SelfCell(id: row.id, weight: false)) }
    #expect(store.storageError)
    try manager.removeItem(at: draft)
    try manager.moveItem(at: backup, to: draft)
    await store.start(SelfWorkout(start: .now, exercises: [SelfMove(id: UUID())]))
    await store.undo()
    #expect(store.active?.sets.first?.reps == 7)
  }
}

extension SelfTrainRepairTests {
  @Test func csvCountsCheckedSetsFromZero() {
    var ledger = SelfLedger()
    let rows = [SelfSet(), SelfSet(reps: 5, completed: .now), SelfSet(reps: 3, completed: .now)]
    ledger.save(SelfWorkout(start: .now, exercises: [SelfMove(id: UUID(), sets: rows)]))
    #expect(ledger.csvRows().map { $0.components(separatedBy: ",")[3] } == ["0", "1"])
  }
}

extension SelfTrainRepairTests {
  @Test func conflictDeletionSurvivesLateHistory() throws {
    let samples = SelfTrainContractTests()
    let page = try MeetPRCodec.decoder.decode(SelfPageDTO.self, from: samples.sample("tombstone"))
    let deletion = try #require(page.workouts.first)
    let morning = try MeetPRCodec.decoder.decode(
      SelfChangeDTO.self, from: samples.sample("morning"))
    #expect(morning.id == deletion.id)
    var ledger = SelfLedger()
    ledger.save(try #require(SelfWorkout(morning)))
    ledger.merge(deletion, conflict: true)
    ledger.merge(morning)
    #expect(ledger.workout(morning.id) == nil)
    #expect(ledger.deletions[morning.id] == deletion.revision)
  }
}

extension SelfTrainRepairTests {
  @Test func firstPublicationCanRetryAfterInterruptedDraft() async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let store = SelfTrainStore(student: UUID(), file: file, api: .shared, token: { "test" })
    var invalid = SelfWorkout(start: .now, exercises: [SelfMove(id: UUID())])
    invalid.previousPause = .nan
    await store.start(invalid)
    #expect(store.storageError)
    store.stop()
    let reopened = SelfTrainStore(
      student: store.student, file: file, api: .shared, token: { "test" })
    defer { reopened.stop() }
    #expect(!reopened.storageError)
    #expect(await reopened.commit { $0.available = true })
  }
}

extension SelfTrainRepairTests {
  @Test func sameAccountRingUsesCoachedChangesOnReturn() throws {
    let student = UUID()
    let defaults = UserDefaults.standard
    let key = "meetpr.student.rest_ring.v1.\(student.uuidString)"
    defer { defaults.removeObject(forKey: key) }
    let preferences = UserDefaultsRestTimerSettingsStore()
    let store = SelfTrainStore(student: student, file: file, api: .shared, token: { "test" })
    defer { store.stop() }
    store.configureRing()
    var edited = preferences.ringSettings(for: student)
    edited.mainSeconds = 240
    edited.sound = false
    preferences.saveRingSettings(edited, for: student)
    store.configureRing()
    store.ring.openSettings()
    #expect(store.ring.settings.mainSeconds == 240)
    #expect(!preferences.ringSettings(for: student).sound)
  }
}

extension SelfTrainRepairTests {
  @Test func manualPRBetweenSetsChangesAwardThreshold() {
    var ledger = SelfDemo.new.seed()
    let time = SelfClock.date("2026-12-25") + 36000
    let move = SelfMove(
      id: ledger.days[0].exerciseIds[0],
      sets: [
        SelfSet(weight: 90, reps: 1, completed: time),
        SelfSet(weight: 120, reps: 1, completed: time + 60),
      ])
    var workout = SelfWorkout(start: time, exercises: [move])
    workout.finish(at: time + 90)
    ledger.save(workout)
    func entry(_ weight: Double, _ offset: Double) -> SelfPRDTO {
      SelfPRDTO(
        id: UUID(), lift: .squat, entryDate: workout.day, weightKg: weight,
        recordedAt: time + offset)
    }
    ledger.entries = [entry(100, -60), entry(150, 30)]
    #expect(ledger.personalBest(move, in: workout) == nil)
    ledger.entries = [entry(150, -60), entry(100, 30)]
    #expect(ledger.personalBest(move, in: workout) == 120)
  }
}

private struct StanceFixture {
  let conventional = Self.pull(.conventional)
  let sumo = Self.pull(.sumo)

  static func pull(_ stance: CompetitionStance) -> Exercise {
    Exercise(
      id: UUID(), name: stance.rawValue, exerciseType: .mainLift, mainLiftFamily: .deadlift,
      isCompetitionLift: true, competitionStance: stance, muscleGroups: [], equipment: [],
      createdAt: .now)
  }

  /// Awards for conventional then sumo, `gap` seconds apart, after an optional earlier best.
  func awards(
    _ first: Double, _ second: Double, prior: Double? = 200, gap: Double = 60,
    lowered: Double? = nil, backfilled: Bool = false
  ) -> [Double?] {
    var ledger = SelfDemo.new.seed()
    ledger.catalog = [conventional.id: conventional, sumo.id: sumo]
    let start = SelfClock.date("2026-12-25") + 36000
    if let prior {
      let past = start - 5 * 86_400
      ledger.save(workout(start: past, [move(conventional, prior, at: past)]))
    }
    ledger.entries = []
    if let lowered {
      ledger.entries.append(
        SelfPRDTO(
          id: UUID(), lift: .deadlift, entryDate: "2026-12-25", weightKg: lowered,
          recordedAt: start + 30))
    }
    let tick = backfilled ? start + 3 * 86_400 : start
    let now = workout(
      start: start,
      [move(conventional, first, at: tick), move(sumo, second, at: tick + gap)])
    return now.exercises.map { ledger.personalBest($0, in: now) }
  }

  private func move(_ exercise: Exercise, _ weight: Double, at time: Date) -> SelfMove {
    SelfMove(id: exercise.id, sets: [SelfSet(weight: weight, reps: 1, completed: time)])
  }

  private func workout(start: Date, _ moves: [SelfMove]) -> SelfWorkout {
    var workout = SelfWorkout(start: start, exercises: moves)
    workout.finish(at: start + 600)
    return workout
  }
}

extension SelfTrainRepairTests {
  @Test func sumoPullIsAPROnlyWhenItBeatsTheRecordAcrossStances() {
    let lifts = StanceFixture()
    #expect(lifts.awards(150, 185) == [nil, nil])
    #expect(lifts.awards(150, 205) == [nil, 205])
    #expect(lifts.awards(210, 205) == [210, nil])
    #expect(lifts.awards(150, 205, prior: nil) == [nil, nil])
  }

  @Test func stancesTickedTogetherOrAfterALoweredPRStillEarnTheBadge() {
    let lifts = StanceFixture()
    // "Finish all" ticks both stances at the same instant.
    #expect(lifts.awards(205, 205, gap: 0) == [205, nil])
    #expect(lifts.awards(205, 210, gap: 0) == [205, 210])
    #expect(lifts.awards(190, 185, lowered: 180) == [nil, 185])
    // Backfilled sets share the end of their day, so the real tick decides, not the page.
    #expect(lifts.awards(205, 205, gap: -60, backfilled: true) == [nil, 205])
  }
}

extension SelfTrainRepairTests {
  @Test func estimateUsesTickOrderInsteadOfDisplayOrder() throws {
    var ledger = SelfDemo.new.seed()
    let time = SelfClock.date("2026-12-25") + 36000
    let move = SelfMove(
      id: ledger.days[0].exerciseIds[0],
      sets: [
        SelfSet(weight: 120, reps: 1, rpe: 10, completed: time + 20),
        SelfSet(weight: 100, reps: 1, rpe: 10, completed: time),
      ])
    var workout = SelfWorkout(start: time, exercises: [move])
    workout.finish(at: time + 60)
    ledger.save(workout)
    #expect(ledger.estimates().best(.squat, on: workout.day) == 100)
  }
}

extension SelfTrainRepairTests {
  @Test func flushDuringSendDrainsNewRevisionWithoutBackoff() async {
    defer { try? FileManager.default.removeItem(at: file) }
    let started = AsyncStream.makeStream(of: Void.self)
    let resume = AsyncStream.makeStream(of: Void.self)
    let api = APIClient { _ in
      started.continuation.yield(())
      for await _ in resume.stream { break }
      return APIResponse(data: Data(), statusCode: 204)
    }
    let store = SelfTrainStore(student: UUID(), file: file, api: api, token: { "test" })
    defer { store.stop() }
    let move = SelfMove(id: UUID(), sets: [SelfSet(reps: 5)])
    await store.start(SelfWorkout(start: .now, exercises: [move]))
    async let first: Void = store.flush()
    for await _ in started.stream { break }
    #expect(await store.finish(all: true) == .ready(1))
    await store.flush()
    resume.continuation.finish()
    await first
    #expect(!store.pending)
  }
}

extension SelfTrainRepairTests {
  @Test func enterDuringRefreshPullsWithNewMode() async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let started = AsyncStream.makeStream(of: Void.self)
    let resume = AsyncStream.makeStream(of: Void.self)
    let profile = try MeetPRCodec.encoder.encode(
      SelfProfileDTO(
        trainingMode: .independent, needsChoice: false, days: [], prEntries: [], exercises: []))
    let api = APIClient { request in
      switch request.url?.lastPathComponent {
      case "state":
        started.continuation.yield(())
        for await _ in resume.stream { break }
        return APIResponse(data: profile, statusCode: 200)
      case "mode": return APIResponse(data: profile, statusCode: 200)
      case "workouts":
        let page = #"{"workouts":[],"has_more":false,"next":42}"#
        return APIResponse(data: Data(page.utf8), statusCode: 200)
      default: return APIResponse(data: Data(), statusCode: 204)
      }
    }
    let store = SelfTrainStore(student: UUID(), file: file, api: api, token: { "test" })
    defer { store.stop() }
    async let refresh: Void = store.refresh()
    for await _ in started.stream { break }
    await store.choose(.independent)
    await store.flush()
    resume.continuation.finish()
    await refresh
    #expect(store.ledger.cursor == 42)
  }
}

extension SelfTrainRepairTests {
  @Test func homeCachesUntilHistoryDayOrPlanChanges() async throws {
    let seed = SelfDemo.regular.seed()
    defer { try? FileManager.default.removeItem(at: file) }
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed),
      seed: seed, token: { "demo" })
    defer { store.stop() }
    let today = SelfClock.day(.now)
    let cached = store.home(on: today)
    #expect(cached === store.home(on: today))
    #expect(cached !== store.home(on: SelfClock.offset(today, by: 1)))
    let before = store.home(on: today)
    let draft = SelfWorkout(
      start: .now, exercises: [SelfMove(id: UUID(), sets: [SelfSet(reps: 5)])])
    await store.start(draft)
    #expect(before === store.home(on: today))
    #expect(await store.finish(all: true) == .ready(1))
    let finished = store.home(on: today)
    #expect(finished !== before)
    #expect(finished.latestByDay[today]?.id == draft.id)
    await store.setDay(SelfDayDTO(id: UUID(), name: "A", position: 0, exerciseIds: []))
    #expect(store.home(on: today).days.first?.name == "A")
  }
}

extension SelfTrainRepairTests {
  @Test func coachedLaunchDefersShardsAndPreservesThemUntilEntry() async throws {
    let seed = SelfDemo.coached.seed()
    let student = UUID()
    let manager = FileManager.default
    defer { try? manager.removeItem(at: file) }
    let api = SelfDemo.client(seed)
    let first = SelfTrainStore(
      student: student, file: file, api: api, seed: seed, token: { "test" })
    #expect(await first.commit { $0.available = true })
    first.stop()
    let files = try manager.contentsOfDirectory(at: file, includingPropertiesForKeys: nil)
    let history = try #require(files.first { $0.lastPathComponent.hasPrefix("history-") })
    let hidden = file.appending(path: "hidden")
    try manager.moveItem(at: history, to: hidden)
    let store = SelfTrainStore(launching: student, file: file, api: api, token: { "test" })
    defer { store.stop() }
    await store.refresh(launch: true)
    #expect(store.ledger.mode == .coached)
    #expect(store.ledger.catalog.isEmpty)
    #expect(!store.storageError)
    let export = ExportDataViewModel(
      logs: InMemoryStudentTrainingLogRepository(),
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [:])))
    defer { export.discardExport() }
    await export.export(studentID: student, selfTrain: store)
    #expect(export.state == .failed(StudentStrings.localized(.exportDataSheet001)))
    try manager.moveItem(at: hidden, to: history)
    #expect(try await store.exportRows() == seed.csvRows())
    #expect(store.ledger.catalog.isEmpty)
    await store.choose(.independent)
    #expect(store.ledger.history == seed.history)
    #expect(store.latestMoves.isEmpty == false)
  }
}

extension SelfTrainRepairTests {
  @Test func emptyDirectoryAllowsFirstPublish() async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let account = file.appending(path: "account")
    try FileManager.default.createDirectory(at: account, withIntermediateDirectories: true)
    let store = SelfTrainStore(launching: UUID(), file: account, api: .shared, token: { "test" })
    defer { store.stop() }
    #expect(await store.loadDetails())
    #expect(store.ledger.history.isEmpty)
    #expect(await store.commit { $0.available = true })
  }

  @Test func deferredQueueStillBlocksDeletionAndLogout() async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.new.seed()
    let original = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed),
      seed: seed, token: { "test" })
    await original.play(seed.days[0])
    original.stop()
    let store = SelfTrainStore(
      launching: original.student, file: file, api: original.api,
      token: { "test" })
    defer { store.stop() }
    let account = InMemoryAccountRepository()
    let model = DeleteAccountViewModel(account: account, selfTrain: store) {}
    model.confirmationText = DeleteAccountViewModel.requiredWord
    await model.submit()
    #expect(model.showsPendingWarning)
    #expect(await !account.deleted)
    await store.requestExit { Issue.record("Should wait for warning") }
    #expect(store.exitWarning != nil)
    #expect(store.ledger.catalog.isEmpty)
    store.cancelExit()
    await model.uploadBeforeDeletion(for: try #require(model.warningID))
    #expect(!model.showsPendingWarning)
    #expect(!store.pending)
  }

  @Test func queuedEditThenTickPublishesDurableReps() async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let store = SelfTrainStore(student: UUID(), file: file, api: .shared, token: { "test" })
    defer { store.stop() }
    let row = SelfSet(reps: 5)
    let move = SelfMove(id: UUID(), sets: [row])
    await store.start(SelfWorkout(start: .now, exercises: [move]))
    store.enqueue {
      await store.update { $0.input("7", cell: SelfCell(id: row.id, weight: false)) }
    }
    store.enqueue { _ = await store.tick(row, move: move) }
    #expect(store.active?.checked.isEmpty == true)
    await store.finishEdits()
    #expect(store.active?.checked.first?.reps == 7)
    #expect(try SelfStorage(directory: file).load()?.active?.checked.first?.reps == 7)
  }
}

extension SelfTrainRepairTests {
  @Test func storageFailureWarnsAboutUnsavedChangesInEveryLanguage() {
    #expect(selfText("storage.failed", language: .english).contains("unsaved"))
    #expect(selfText("storage.failed", language: .simplifiedChinese).contains("未保存"))
    #expect(selfText("storage.failed", language: .traditionalChinese).contains("未儲存"))
  }
}

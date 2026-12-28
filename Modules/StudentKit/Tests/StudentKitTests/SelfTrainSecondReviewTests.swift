import CoreModels
import Foundation
import Networking
import Testing
import ViewInspector

@testable import StudentKit

@MainActor struct SelfTrainSecondReviewTests {
  private let file = URL.temporaryDirectory.appending(path: UUID().uuidString)

  @Test(arguments: [true, false])
  func coachedLaunchClosesAndSendsIndependentWork(alreadySent: Bool) async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let time = SelfClock.date("2026-12-25") + 36000
    let row = SelfSet(reps: 5, completed: time)
    var workout = SelfWorkout(start: time, exercises: [SelfMove(id: UUID(), sets: [row])])
    if !alreadySent { workout.finish(at: time) }
    var seed = SelfLedger()
    seed.save(workout)
    if alreadySent { seed.dirty = [:] }
    let storage = SelfStorage(directory: file)
    try storage.write(&seed, replacing: nil)
    let store = SelfTrainStore(
      launching: UUID(), file: file, api: SelfDemo.client(seed), token: { "test" })
    defer { store.stop() }
    #expect(!store.loadedDetails)
    await store.refresh(launch: true, now: time + 86400)
    #expect(store.ledger.mode == .coached)
    let saved = try #require(try storage.load())
    #expect(saved.workout(workout.id)?.finished != nil)
    #expect(saved.dirty.isEmpty)
  }
}

extension SelfTrainSecondReviewTests {
  @Test func borrowingSessionForExitPreservesHostLogout() async throws {
    let student = UUID()
    let videos = VideoUploadHarness().manager
    let runtime = StudentSetSyncRuntime(
      identity: { student },
      factory: { id, _ in
        let queue = try SetSyncQueue(studentID: id, storage: MemorySetSyncStorage()) {
          .planned($0.plannedLog)
        }
        return StudentSetSyncSession(
          queue: queue, plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore()),
          onLogout: {})
      })
    var checks = 0
    let host = try runtime.session(studentID: student, videos: videos) { checks += 1 }
    defer { host.stop() }
    runtime.foregroundStarted(studentID: student)
    let borrowed = try runtime.session(studentID: student, videos: videos, onLogout: {})
    #expect(borrowed === host)
    await host.requestLogout()
    #expect(checks == 1)
  }
}

extension SelfTrainSecondReviewTests {
  @Test func hostCanTakeOverDuringExitUpload() async throws {
    let started = AsyncStream.makeStream(of: Void.self)
    let resume = AsyncStream.makeStream(of: Void.self)
    let queue = try SetSyncQueue(studentID: UUID(), storage: MemorySetSyncStorage()) { item in
      started.continuation.finish()
      for await _ in resume.stream { break }
      return .planned(item.plannedLog)
    }
    let session = StudentSetSyncSession(
      queue: queue, plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore()),
      onLogout: {})
    defer { session.stop() }
    try queue.enqueue(dayID: UUID(), trainingDate: .now, draft: SetSyncQueueTests.draft())
    let upload = Task { await session.uploadPending() }
    for await _ in started.stream { break }
    session.start()
    resume.continuation.finish()
    await upload.value
    try queue.enqueue(dayID: UUID(), trainingDate: .now, draft: SetSyncQueueTests.draft())
    await queue.worker?.value
    #expect(queue.pendingCount == 0)
  }
}

extension SelfTrainSecondReviewTests {
  @Test func rapidAnswersAndClosePersistAllFields() async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.regular.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "test" })
    defer { store.stop() }
    let workout = try #require(seed.workouts.values.first)
    store.rewardID = workout.id
    store.reviewing = true
    let review = try SelfReview(store: store, workout: workout).inspect()
    let fields = review.findAll(ViewType.TextField.self)
    try #require(fields.count == 3)
    try fields[0].setInput("goal")
    try fields[1].setInput("done")
    try fields[2].setInput("last")
    try review.find(button: selfText("review.close")).tap()
    await store.finishEdits()
    let saved = try SelfStorage(directory: file).load()?.workout(workout.id)
    #expect(saved?.reflection == SelfReflection(goal: "goal", achieved: "done", improve: "last"))
    #expect(store.rewardID == nil)
  }

  @Test func orphanReflectionDoesNotBlockHistoryOrQueueDeletion() throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let storage = SelfStorage(directory: file)
    var seed = SelfDemo.regular.seed()
    try storage.write(&seed, replacing: nil)
    let previous = seed
    let id = UUID()
    seed.reflectionEdit = .init(id: id, revision: 8, reflection: .init(goal: "late"))
    seed.dirty[id] = 8
    try storage.write(&seed, replacing: previous)
    let loaded = try #require(try storage.load())
    #expect(loaded.reflectionEdit == nil)
    #expect(loaded.dirty[id] == nil)
    #expect(loaded.history == previous.history)
  }

  @Test(arguments: [false, true])
  func resumeUsesLatestWorkoutOrHonorsDeletion(deleted: Bool) async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    var seed = SelfLedger()
    let move = SelfMove(id: UUID(), sets: [SelfSet(reps: 5, completed: .now)])
    var old = SelfWorkout(start: .now, exercises: [move])
    old.finish(at: .now)
    old.revision = 5
    var latest = old
    latest.revision = 7
    latest.exercises[0].sets.append(SelfSet(reps: 8, completed: .now))
    if deleted { seed.deletions[old.id] = 7 } else { seed.workouts[old.id] = latest }
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "test" })
    defer { store.stop() }
    await store.reopen(old)
    if deleted {
      #expect(store.active == nil)
      #expect(store.ledger.dirty[old.id] == nil)
    } else {
      #expect(store.active?.checked.count == 2)
      await store.discard()
      #expect(store.ledger.workout(old.id)?.checked.count == 2)
    }
  }

  @Test func addingSetUsesLastSavedNumbers() async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let store = SelfTrainStore(student: UUID(), file: file, api: .shared, token: { "test" })
    defer { store.stop() }
    let stale = SelfMove(id: UUID(), sets: [SelfSet(reps: 5)])
    await store.start(SelfWorkout(start: .now, exercises: [stale]))
    await store.update { $0.exercises[0].sets[0].reps = 8 }
    _ = await store.addSet(stale)
    #expect(store.active?.sets.last?.reps == 8)
  }
}

extension SelfTrainSecondReviewTests {
  @Test func profileWaitingForDiskCannotUndoAcknowledgedWrites() async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.new.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "test" })
    defer { store.stop() }
    let old = SelfProfileDTO(
      trainingMode: .independent, needsChoice: false, days: seed.days,
      prEntries: [], exercises: [])
    let snapshot = store.profileWrites
    await store.deleteDay(seed.days[0])
    await store.record(.squat, weight: 123)
    await store.flush()
    try #require(!store.pending)
    _ = await store.applyProfile(old, version: store.modeVersion, writes: snapshot)
    #expect(store.ledger.entries.first?.weightKg == 123)
    #expect(store.ledger.days == [seed.days[1]])
  }

  @Test func oldPlanCannotChangeCurrentAccountMode() async {
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.regular.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "test" })
    defer { store.stop() }
    let pending = SelfTrainPushTests.Pending()
    pending.pendingRoute = .planUpdated(studentID: UUID(), planID: UUID())
    await store.routePush(pending)
    #expect(store.ledger.mode == .independent)
    #expect(store.modeVersion == 0)
    pending.pendingRoute = .chatMessage(conversationID: UUID())
    await store.routePush(pending)
    #expect(store.ledger.mode == .independent)
    pending.pendingRoute = .planPublished(studentID: store.student, planID: UUID())
    await store.routePush(pending)
    #expect(store.ledger.mode == .coached)
  }
}

extension SelfTrainSecondReviewTests {
  @Test func completionReminderPersistsBothDirections() async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let store = SelfTrainStore(student: UUID(), file: file, api: .shared, token: { "test" })
    defer { store.stop() }
    for enabled in [false, true] {
      store.setCompletionReminder(enabled)
      await store.finishEdits()
      #expect(store.remindsBeforeCompletion == enabled)
      #expect(try SelfStorage(directory: file).load()?.completeAll == !enabled)
    }
  }
}

extension SelfTrainSecondReviewTests {
  @Test(arguments: ["regular", "new", "coached"])
  func appSeedRestoresSelectedPersona(name: String) async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let persona = try #require(SelfDemo.launch(["MeetPR", "-self-train", name]))
    let seed = persona.makeSeed()
    let store = seed.store(
      student: UUID(), root: file, controller: NoOpRestTimerActivityController())
    defer { store.stop() }
    await store.refresh(launch: true)
    #expect(store.choice == (name == "new"))
    #expect(store.ledger.mode == (name == "regular" ? .independent : .coached))
    #expect(store.ledger.history.isEmpty == (name == "new"))
  }
}

@MainActor private final class ReminderSpy: RestTimerActivityControlling {
  var deadline: Date?
  func start(endsAt: Date, totalSeconds: Int) { deadline = endsAt }
  func update(endsAt: Date, totalSeconds: Int) { deadline = endsAt }
  func end() { deadline = nil }
}

@MainActor @Test func onlyLastStartedRingMayEndSystemReminders() {
  var now = Date(timeIntervalSince1970: 1000)
  let system = ReminderSpy()
  let coach = RestRingSession(controller: system, now: { now })
  let independent = RestRingSession(controller: system, now: { now })
  coach.reminders = independent.reminders
  defer {
    coach.end()
    independent.end()
  }
  coach.start(seconds: 30, exercise: "A", triggeredBy: SetSyncQueueTests.draft())
  independent.restoreCountdown(
    end: now + 120, seconds: 120, exercise: "B", setID: UUID())
  now.addTimeInterval(31)
  coach.tick()
  #expect(coach.model.phase == .done)
  #expect(system.deadline == now + 89)
  coach.start(seconds: 60, exercise: "A", triggeredBy: SetSyncQueueTests.draft())
  independent.reclaimReminders()
  #expect(system.deadline == now + 89)
  coach.end()
  #expect(system.deadline == now + 89)
  independent.end()
  #expect(system.deadline == nil)
}

@MainActor @Test func coachedRingReadsSharedChangesBeforeOpeningAndChecking() async throws {
  let suite = UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let preferences = UserDefaultsRestTimerSettingsStore(defaults: defaults)
  let student = StudentDemoSeed.studentID
  let time = Date(timeIntervalSince1970: 1_768_262_400)
  let plan = StudentDemoSeed.makePlanView(today: time)
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
    logs: InMemoryStudentTrainingLogRepository(), e1rm: InMemoryE1RMRepository(),
    restTimerSettings: preferences, now: { time })
  await model.load(date: time, studentID: student)
  defer { model.restRing.end() }
  var latest = preferences.ringSettings(for: student)
  latest.mainSeconds = 240
  latest.sound = false
  preferences.saveRingSettings(latest, for: student)
  model.restRing.openSettings()
  #expect(model.restRing.settings.mainSeconds == 240)
  #expect(!preferences.ringSettings(for: student).sound)
  model.restRing.dismiss()
  latest.mainSeconds = 255
  preferences.saveRingSettings(latest, for: student)
  let row = try #require(model.currentDrafts?.first(where: { $0.isMainLift }))
  await model.cycleSetResult(id: row.id)
  #expect(model.restRing.model.totalSeconds == 255)
  #expect(!preferences.ringSettings(for: student).sound)
}

extension SelfTrainSecondReviewTests {
  @Test func pauseCannotClearSavedRestWhenRingStops() async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    var seed = SelfLedger()
    seed.mode = .independent
    let row = SelfSet(reps: 5)
    var workout = SelfWorkout(start: .now, exercises: [SelfMove(id: UUID(), sets: [row])])
    workout.check(row.id, at: .now, rest: 120)
    seed.active = workout
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "test" })
    defer { store.stop() }
    store.syncRing()
    await store.togglePause()
    store.syncRing()
    await store.persistRing(store.ring.model.endsAt, for: store.ringTrigger)
    let paused = try SelfStorage(directory: file).load()?.active
    #expect(paused?.rest?.setID == row.id)
    await store.togglePause()
    store.syncRing()
    #expect(store.ring.model.phase == .running)
  }

  @Test func deletedWorkoutIgnoresQueuedReflection() async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    var seed = SelfDemo.regular.seed()
    let id = try #require(seed.workouts.keys.first)
    seed.workouts[id] = nil
    seed.deletions[id] = 7
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "test" })
    defer { store.stop() }
    store.rewardID = id
    await store.reflect(id, field: \.goal, value: "late")
    #expect(store.ledger.reflectionEdit == nil)
    #expect(store.ledger.dirty[id] == nil)
    #expect(store.ledger.deletions[id] == 7)
  }
}

extension SelfTrainSecondReviewTests {
  @Test func returningToCoachReclaimsOnlyAnUnexpiredTimer() async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let system = ReminderSpy()
    let seed = SelfLedger()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), controller: system, seed: seed,
      token: { "test" })
    let coach = RestRingSession(controller: system)
    store.registerCoachRing(coach)
    defer { store.stop() }
    coach.start(seconds: 60, exercise: "A", triggeredBy: SetSyncQueueTests.draft())
    let deadline = try #require(coach.model.endsAt)
    store.ring.restoreCountdown(end: .now + 120, seconds: 120, exercise: "B", setID: UUID())
    #expect(system.deadline != deadline)
    store.restoreVisibleRing()
    #expect(system.deadline == deadline)
    store.ring.end()
    #expect(system.deadline == deadline)
    coach.end()
    store.ring.restoreCountdown(end: .now + 120, seconds: 120, exercise: "B", setID: UUID())
    store.restoreVisibleRing()
    #expect(system.deadline == store.ring.model.endsAt)
  }

  @Test func legacyDraftWithoutRecoveryFlagStillCloses() async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let now = Date.now
    let start = now - 86400
    var seed = SelfLedger()
    seed.active = SelfWorkout(start: start, exercises: [])
    let storage = SelfStorage(directory: file)
    try storage.write(&seed, replacing: nil)
    seed.needsRecovery = nil
    try JSONEncoder().encode(seed).write(to: file.appending(path: "draft.json"))
    let store = SelfTrainStore(
      launching: UUID(), file: file, api: SelfDemo.client(seed), token: { "test" })
    defer { store.stop() }
    await store.refresh(launch: true, now: now)
    #expect(store.loadedDetails)
    #expect(try storage.load()?.active == nil)
  }
}

import CoreModels
import Foundation
import Testing

@testable import StudentKit

/// Spec 030 §B2 invariants, run against a frozen injected clock.
///
/// Frozen at the seed's own UTC-midnight anchor so `day[3].date == frozenNow`
/// and "today" resolves to day-offset 3 in every timezone at every hour
/// (mechanism documented in TodayWorkoutPRHookTests).
private let frozenNow = Date(timeIntervalSince1970: 1_768_262_400)  // 2026-01-13 00:00:00 UTC

@MainActor
private func makeViewModel(
  now: Date = frozenNow,
  plan: StudentPlanView = StudentDemoSeed.makePlanView(today: frozenNow),
  restTimerSettings: (any StudentRestTimerSettingsStoring)? = nil,
  restTimerActivityController: any RestTimerActivityControlling =
    NoOpRestTimerActivityController()
) async throws -> TodayWorkoutViewModel {
  let studentID = StudentDemoSeed.studentID
  let store = TestStudentPlanStore(seed: [studentID: plan])
  let settings = try restTimerSettings ?? testRestTimerSettingsStore().store
  let viewModel = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: store),
    logs: InMemoryStudentTrainingLogRepository(),
    e1rm: InMemoryE1RMRepository(),
    restTimerSettings: settings,
    restTimerActivityController: restTimerActivityController,
    now: { now }
  )
  await viewModel.load(date: frozenNow, studentID: studentID)
  guard case .loaded = viewModel.state else {
    throw RestTimerTestFailure("expected loaded, got \(viewModel.state)")
  }
  return viewModel
}

private struct RestTimerTestFailure: Error, CustomStringConvertible {
  let description: String
  init(_ description: String) { self.description = description }
}

@MainActor
private final class RestTimerActivityControllerSpy: RestTimerActivityControlling {
  enum Event: Equatable {
    case start(endsAt: Date, totalSeconds: Int)
    case update(endsAt: Date, totalSeconds: Int)
    case end
  }

  private(set) var events: [Event] = []

  func start(endsAt: Date, totalSeconds: Int) {
    events.append(.start(endsAt: endsAt, totalSeconds: totalSeconds))
  }

  func update(endsAt: Date, totalSeconds: Int) {
    events.append(.update(endsAt: endsAt, totalSeconds: totalSeconds))
  }

  func end() {
    events.append(.end)
  }
}

@MainActor
@Test func checkedSetStartsRestForItsExerciseAndSignalsOneImpact() async throws {
  let model = try await makeViewModel()
  let row = try #require(model.currentDrafts?.first(where: { $0.isMainLift }))
  model.restRing.settings.mainSeconds = 225
  #expect(model.restRing.model.phase == .idle)

  await model.cycleSetResult(id: row.id)

  #expect(model.restRing.model.phase == .running)
  #expect(model.restRing.model.totalSeconds == 225)
  #expect(model.restRing.model.exercise == row.displayExerciseName)
  #expect(model.inlineCompletionFeedback == 1)
}

@MainActor
@Test func checkedSetRestartsWithItsOwnDuration() async throws {
  let activity = RestTimerActivityControllerSpy()
  let model = try await makeViewModel(
    plan: planReplacingFirstSet(restSeconds: 75), restTimerActivityController: activity)
  let rows = try #require(model.currentDrafts)
  let coached = try #require(rows.first { $0.prescribed.restSeconds == 75 })
  let variation = try #require(rows.first { !$0.isMainLift && !$0.isAccessory })
  let accessory = try #require(rows.first { $0.isAccessory })
  await model.cycleSetResult(id: coached.id)
  #expect(model.restTimer?.totalSeconds == 75)

  model.restRing.settings.mainSeconds = 240
  await model.cycleSetResult(id: variation.id)
  #expect(model.restTimer?.totalSeconds == 240)
  model.restRing.settings.accessorySeconds = 90
  await model.cycleSetResult(id: accessory.id)
  #expect(model.restRing.model.exercise == accessory.displayExerciseName)
  #expect(model.inlineCompletionFeedback == 3)
  #expect(
    activity.events == [
      .start(endsAt: frozenNow.addingTimeInterval(75), totalSeconds: 75), .end,
      .start(endsAt: frozenNow.addingTimeInterval(240), totalSeconds: 240), .end,
      .start(endsAt: frozenNow.addingTimeInterval(90), totalSeconds: 90),
    ])
}

@MainActor
@Test func checkedSetClearOnlyStopsTheTriggeringSet() async throws {
  let activity = RestTimerActivityControllerSpy()
  let model = try await makeViewModel(restTimerActivityController: activity)
  let rows = try #require(model.currentDrafts)
  let first = try #require(rows.first)
  let second = try #require(rows.dropFirst().first)
  await model.cycleSetResult(id: first.id)
  await model.cycleSetResult(id: second.id)
  let running = model.restRing.model
  let events = activity.events

  await model.cycleSetResult(id: first.id)
  await model.cycleSetResult(id: first.id)
  await model.cycleSetResult(id: second.id)
  #expect(model.restRing.model == running)
  #expect(activity.events == events)
  await model.cycleSetResult(id: second.id)
  #expect(model.restRing.model.phase == .idle)
  #expect(activity.events == events + [.end])
  #expect(model.inlineCompletionFeedback == 2)
  #expect(model.inlineWarningFeedback == 2)

  await model.cycleSetResult(id: first.id)
  model.skipRestTimer()
  model.restRing.tap(seconds: 120, exercise: "Bench")
  let manual = model.restRing.model
  await model.cycleSetResult(id: first.id)
  await model.cycleSetResult(id: first.id)
  #expect(model.restRing.model == manual)
  #expect(
    activity.events.last == .start(endsAt: frozenNow.addingTimeInterval(120), totalSeconds: 120))
}

@MainActor
@Test func checkedSetFinishingTheDayEndsRestWithoutRestarting() async throws {
  let activity = RestTimerActivityControllerSpy()
  let model = try await makeViewModel(restTimerActivityController: activity)
  let groups = model.allDaySheet
  let last = try #require(groups.last)
  for group in groups.dropLast() {
    #expect(await model.toggleAllDayExercise(group.id))
  }
  #expect(activity.events.isEmpty)
  let finalRow = try #require(last.rows.last)
  for row in last.rows.dropLast() {
    await model.cycleSetResult(id: row.id)
  }
  #expect(model.restRing.model.phase == .running)
  let before = activity.events
  await model.cycleSetResult(id: finalRow.id)
  #expect(model.completionPhase == .celebration)
  #expect(model.restRing.model.phase == .idle)
  #expect(activity.events == before + [.end])
}

private func planWithWarmupAndBackoffs() throws -> StudentPlanView {
  let exercise = try #require(
    StudentDemoSeed.makePlanView(today: frozenNow).days.first?.exercises.first?.exercise)
  let sets = [
    PrescribedSet(
      id: UUID(), setIndex: 0, setType: .warmup, weightKg: 60, reps: 5, restSeconds: 45),
    PrescribedSet(id: UUID(), setIndex: 1, weightKg: 100, reps: 3, restSeconds: 240),
    PrescribedSet(
      id: UUID(), setIndex: 2, setType: .backoff, topSetDropKg: 10, reps: 5, restSeconds: 90),
    PrescribedSet(
      id: UUID(), setIndex: 3, setType: .backoff, topSetDropKg: 10, reps: 5, restSeconds: 90),
  ]
  let slot = StudentPlanExercise(
    id: UUID(), exercise: exercise, sequenceIndex: 0, prescribedSets: sets)
  let day = StudentPlanDay(id: UUID(), date: frozenNow, exercises: [slot])
  return StudentPlanView(cycleID: UUID(), weekIndex: 1, startDate: frozenNow, days: [day])
}

@MainActor
struct TodayWorkoutRestTimerTests {
  @Test func checkedPrescribedWarmupCompletesWithoutStartingRest() async throws {
    let model = try await makeViewModel(plan: planWithWarmupAndBackoffs())
    let warmup = try #require(model.currentDrafts?.first { $0.prescribed.setType == .warmup })

    await model.cycleSetResult(id: warmup.id)

    let saved = try #require(model.currentDrafts?.first { $0.id == warmup.id })
    #expect(saved.completed && !saved.failed)
    #expect(model.inlineCompletionFeedback == 1)
    #expect(model.restRing.model.phase == .idle)
  }

  @Test func checkedPrescribedWarmupPreservesRunningRest() async throws {
    let model = try await makeViewModel(plan: planWithWarmupAndBackoffs())
    let rows = try #require(model.currentDrafts)
    let top = try #require(rows.first { $0.prescribed.setType == .working })
    let warmup = try #require(rows.first { $0.prescribed.setType == .warmup })
    await model.cycleSetResult(id: top.id)
    let endsAt = try #require(model.restRing.model.endsAt)
    #expect(model.restRing.model.triggeringSetID == top.id)

    await model.cycleSetResult(id: warmup.id)

    #expect(model.restRing.model.phase == .running)
    #expect(model.restRing.model.triggeringSetID == top.id)
    #expect(model.restRing.model.endsAt == endsAt)
  }

  @Test func checkedTopSetAndBackoffStartTheirOwnRestDurations() async throws {
    let model = try await makeViewModel(plan: planWithWarmupAndBackoffs())
    let rows = try #require(model.currentDrafts)
    let top = try #require(rows.first { $0.prescribed.setType == .working })
    let backoff = try #require(rows.first { $0.prescribed.topSetDropKg != nil })

    await model.cycleSetResult(id: top.id)
    #expect(model.restRing.model.triggeringSetID == top.id)
    #expect(model.restRing.model.totalSeconds == 240)
    await model.cycleSetResult(id: backoff.id)
    #expect(model.restRing.model.triggeringSetID == backoff.id)
    #expect(model.restRing.model.totalSeconds == 90)
  }
}

@MainActor
@Test func checkedSetExcludesWarmupsAndExtraSets() async throws {
  let model = try await makeViewModel()
  let exercise = try #require(model.allDaySheet.first)
  let warmup = try #require(model.addWarmupSet(exerciseID: exercise.id))
  model.addExtraSet(exerciseID: exercise.id, copyLastVisible: true)
  let extra = try #require(model.currentDrafts?.first { $0.isExtra && !$0.isWarmup })
  await model.cycleSetResult(id: warmup)
  await model.cycleSetResult(id: extra.id)
  #expect(model.restRing.model.phase == .idle)
  #expect(model.inlineCompletionFeedback == 0)
}

@MainActor
@Test(arguments: [0.0, -86_400.0], ["manual", "backfill"])
func checkedSetOnCompletedDayRestsOnlyForWritableRows(offset: TimeInterval, source: String)
  async throws
{
  let base = StudentDemoSeed.makePlanView(today: frozenNow)
  let day = try #require(
    base.days.first { Calendar.current.isDate($0.date, inSameDayAs: frozenNow) })
  let completed = day.replacingCompletion(
    completedAt: frozenNow.addingTimeInterval(offset), source: source)
  let plan = StudentPlanView(
    cycleID: base.cycleID, weekIndex: base.weekIndex, startDate: base.startDate, days: [completed])
  let model = try await makeViewModel(plan: plan)
  let row = try #require(model.currentDrafts?.first)
  #expect(model.canWrite(completed) == (source == "manual" && offset == 0))
  await model.cycleSetResult(id: row.id)
  #expect(model.restRing.model.phase == (source == "manual" ? .running : .idle))
}

@MainActor
@Test func checkedSetStartsOfflineOnlyAfterLocalSave() async throws {
  let student = StudentDemoSeed.studentID
  let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) { _ in
    throw URLError(.notConnectedToInternet)
  }
  let model = try await makeViewModel()
  model.connectSetSync(queue)
  let row = try #require(model.currentDrafts?.first)
  await model.cycleSetResult(id: row.id)
  await queue.drain()
  #expect(queue.isOffline)
  #expect(queue.pendingCount == 1)
  #expect(model.restRing.model.phase == .running)
  #expect(model.inlineCompletionFeedback == 1)
}

@MainActor
@Test func checkedSetIgnoresFailedLocalWrites() async throws {
  let queue = try SetSyncQueue(studentID: StudentDemoSeed.studentID, storage: FailedSetStorage()) {
    .planned($0.plannedLog)
  }
  let model = try await makeViewModel()
  model.connectSetSync(queue)
  let row = try #require(model.currentDrafts?.first)
  await model.cycleSetResult(id: row.id)
  #expect(model.actionErrorMessage != nil)
  #expect(queue.pendingCount == 0)
  #expect(model.restRing.model.phase == .idle)
  #expect(model.inlineCompletionFeedback == 0)
}

@MainActor private struct FailedSetStorage: SetSyncStorage {
  func read(account: UUID, name: String) -> Data? { nil }
  func write(_ data: Data, account: UUID, name: String) throws {
    throw CocoaError(.fileWriteOutOfSpace)
  }
}

@MainActor
@Test func allDayCompletionNeverStartsRestOrLiveActivity() async throws {
  let activity = RestTimerActivityControllerSpy()
  let model = try await makeViewModel(restTimerActivityController: activity)
  #expect(activity.events.isEmpty)
  await model.toggleComplete(rowIndex: 0)
  await model.toggleComplete(rowIndex: 1)
  #expect(model.restTimer == nil)
  #expect(activity.events.isEmpty)
  model.adjustRestTimer(bySeconds: 30)
  #expect(activity.events.isEmpty)
}

@MainActor
@Test func allDayRetainsPreferencesWithoutStartingTheirTimers() async throws {
  let settings = try testRestTimerSettingsStore()
  settings.store.setPreference(
    .custom(lowSeconds: 105, midSeconds: 195, highSeconds: 300),
    for: StudentDemoSeed.studentID)
  let model = try await makeViewModel(
    plan: planReplacingFirstSet(restSeconds: 75), restTimerSettings: settings.store)
  model.updateRPE(rowIndex: 0, rpe: 10)
  await model.toggleComplete(rowIndex: 0)
  #expect(model.restTimer == nil)
  #expect(
    settings.store.preference(for: StudentDemoSeed.studentID)
      == .custom(lowSeconds: 105, midSeconds: 195, highSeconds: 300))
}

private func planReplacingFirstSet(restSeconds: Int?) -> StudentPlanView {
  let plan = StudentDemoSeed.makePlanView(today: frozenNow)
  let calendar = Calendar.current
  guard
    let dayIndex = plan.days.firstIndex(where: {
      calendar.isDate($0.date, inSameDayAs: frozenNow)
    })
  else {
    return plan
  }
  let day = plan.days[dayIndex]
  guard
    let exercise = day.exercises.first,
    let firstSet = exercise.prescribedSets.first
  else { return plan }

  var prescribedSets = exercise.prescribedSets
  prescribedSets[0] = PrescribedSet(
    id: firstSet.id,
    setIndex: firstSet.setIndex,
    weightKg: firstSet.weightKg,
    reps: firstSet.reps,
    repsMax: firstSet.repsMax,
    rpe: firstSet.rpe,
    restSeconds: restSeconds
  )
  var exercises = day.exercises
  exercises[0] = StudentPlanExercise(
    id: exercise.id,
    exercise: exercise.exercise,
    sequenceIndex: exercise.sequenceIndex,
    prescribedSets: prescribedSets
  )
  var days = plan.days
  days[dayIndex] = StudentPlanDay(id: day.id, date: day.date, exercises: exercises)
  return StudentPlanView(
    cycleID: plan.cycleID,
    weekIndex: plan.weekIndex,
    startDate: plan.startDate,
    planKind: plan.planKind,
    days: days
  )
}

private func testRestTimerSettingsStore() throws -> (
  store: UserDefaultsRestTimerSettingsStore, defaults: UserDefaults
) {
  let suiteName = "test.student-rest-timer.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: suiteName))
  defaults.removePersistentDomain(forName: suiteName)
  return (UserDefaultsRestTimerSettingsStore(defaults: defaults), defaults)
}

@MainActor
@Test func currentRestUsesTheJustCheckedSetEvenOutOfOrder() async throws {
  let exercise = try #require(
    StudentDemoSeed.makePlanView(today: frozenNow).days.first?
      .exercises.first?.exercise)
  let sets = [240, 90, 120].enumerated().map { index, seconds in
    PrescribedSet(
      id: UUID(), setIndex: index, weightKg: 100, reps: 5, restSeconds: seconds)
  }
  let slot = StudentPlanExercise(
    id: UUID(), exercise: exercise, sequenceIndex: 0, prescribedSets: sets)
  let day = StudentPlanDay(id: UUID(), date: frozenNow, exercises: [slot])
  let plan = StudentPlanView(cycleID: UUID(), weekIndex: 1, startDate: frozenNow, days: [day])
  let model = try await makeViewModel(plan: plan)
  await model.cycleSetResult(id: sets[2].id)
  #expect(model.currentRestSeconds == 120)
  await model.cycleSetResult(id: sets[1].id)
  #expect(model.currentRestSeconds == 90)
}

// swiftlint:disable file_length
import CoreModels
import Foundation
import Networking
import RepositoryContracts
import Testing
import ViewInspector

@testable import StudentKit

struct TodayWorkoutLocalDayCase: Sendable, CustomTestStringConvertible {
  let identifier: String
  let year: Int
  let month: Int
  let day: Int
  let context: String

  var testDescription: String { "\(identifier)-\(context)" }
}

private let todayWorkoutLocalDayCases = [
  TodayWorkoutLocalDayCase(
    identifier: "Asia/Shanghai", year: 2030, month: 8, day: 18, context: "all-hours"),
  TodayWorkoutLocalDayCase(
    identifier: "Europe/London", year: 2030, month: 1, day: 15, context: "GMT"),
  TodayWorkoutLocalDayCase(
    identifier: "Europe/London", year: 2030, month: 7, day: 15, context: "BST"),
  TodayWorkoutLocalDayCase(
    identifier: "Europe/London", year: 2030, month: 3, day: 31, context: "DST-start"),
  TodayWorkoutLocalDayCase(
    identifier: "Europe/London", year: 2030, month: 10, day: 27, context: "DST-end"),
  TodayWorkoutLocalDayCase(
    identifier: "America/New_York", year: 2030, month: 1, day: 15, context: "standard"),
  TodayWorkoutLocalDayCase(
    identifier: "America/New_York", year: 2030, month: 7, day: 15, context: "daylight"),
  TodayWorkoutLocalDayCase(
    identifier: "America/New_York", year: 2030, month: 3, day: 10, context: "DST-start"),
  TodayWorkoutLocalDayCase(
    identifier: "America/New_York", year: 2030, month: 11, day: 3, context: "DST-end"),
]

@MainActor
@Test(arguments: todayWorkoutLocalDayCases)
func todayWorkoutMatchesTheDeviceDateOnlyValueAcrossTheEntireLocalDay(
  localDayCase: TodayWorkoutLocalDayCase
) async throws {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = try #require(TimeZone(identifier: localDayCase.identifier))

  let localDayStart = try #require(
    calendar.date(
      from: DateComponents(
        year: localDayCase.year,
        month: localDayCase.month,
        day: localDayCase.day
      )
    )
  )
  let nextLocalDayStart = try #require(
    calendar.date(byAdding: .day, value: 1, to: localDayStart)
  )
  let plan = StudentDemoSeed.makePlanView(
    today: localDayStart,
    todayOffset: 0,
    selectedCalendar: calendar
  )
  let expectedDay = try #require(plan.days.first)
  var samples = stride(
    from: localDayStart,
    to: nextLocalDayStart,
    by: 3_600
  ).map { $0 }
  samples.append(nextLocalDayStart.addingTimeInterval(-1))

  for selectedDate in samples {
    let viewModel = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(
        store: TestStudentPlanStore(seed: [StudentDemoSeed.studentID: plan])
      ),
      logs: InMemoryStudentTrainingLogRepository(),
      calendar: calendar
    )

    await viewModel.load(
      date: selectedDate,
      studentID: StudentDemoSeed.studentID,
      preloadedPlan: plan
    )

    guard case .loaded(let day, _) = viewModel.state else {
      var style = Date.FormatStyle.dateTime.year().month().day().hour().minute().second()
      style.timeZone = calendar.timeZone
      let localTime = selectedDate.formatted(style)
      Issue.record("Expected plan day in \(localDayCase.identifier) at \(localTime)")
      continue
    }
    #expect(day.id == expectedDay.id)
  }
}

@MainActor
@Test func studentSessionSummaryAggregatesCompletedSetsOnly() {
  let prescribed = PrescribedSet(
    id: UUID(), setIndex: 0, weightKg: 100, reps: 5, repsMax: nil, rpe: 8)
  func draft(
    weight: Decimal, reps: Int, rpe: Decimal, completed: Bool
  ) -> TodayWorkoutViewModel.SetRowDraft {
    TodayWorkoutViewModel.SetRowDraft(
      id: UUID(), planExerciseID: UUID(), exerciseID: UUID(), exerciseName: "深蹲",
      isAccessory: false,
      prescribed: prescribed, actualWeight: weight, actualReps: reps,
      actualRPE: rpe, completed: completed)
  }

  let summary = StudentSessionSummary(drafts: [
    draft(weight: 100, reps: 5, rpe: 8, completed: true),
    draft(weight: 120, reps: 3, rpe: 9, completed: true),
    draft(weight: 100, reps: 5, rpe: 7, completed: false),
  ])

  #expect(summary.completedSets == 2)
  #expect(summary.totalReps == 8)
  #expect(summary.totalVolumeKg == 860)  // 100*5 + 120*3
  #expect(summary.averageRPE == 8.5)  // (8 + 9) / 2
}

@Test func studentFormattingResultShowsMissingWeightAndOmitsMissingRPE() {
  #expect(StudentFormatting.result(weightKg: 142.5, reps: 5, rpe: 7.5) == "142.5kg × 5 @ RPE 7.5")
  #expect(StudentFormatting.result(weightKg: nil, reps: 5, rpe: 8) == "— × 5 @ RPE 8")
  #expect(StudentFormatting.result(weightKg: 100, reps: 5, rpe: nil) == "100kg × 5")
}

@MainActor
@Test func studentSessionSummaryReportsTopSetPerExercise() {
  let squatID = UUID()
  func draft(
    setIndex: Int, weight: Decimal, reps: Int, rpe: Decimal, completed: Bool
  ) -> TodayWorkoutViewModel.SetRowDraft {
    TodayWorkoutViewModel.SetRowDraft(
      id: UUID(), planExerciseID: squatID, exerciseID: UUID(), exerciseName: "深蹲",
      isAccessory: false,
      prescribed: PrescribedSet(
        id: UUID(), setIndex: setIndex, weightKg: weight, reps: reps, repsMax: nil, rpe: rpe),
      actualWeight: weight, actualReps: reps, actualRPE: rpe, completed: completed)
  }

  let summary = StudentSessionSummary(drafts: [
    draft(setIndex: 0, weight: 100, reps: 5, rpe: 7, completed: true),
    draft(setIndex: 1, weight: 142.5, reps: 5, rpe: 8, completed: true),  // top set
    draft(setIndex: 2, weight: 150, reps: 5, rpe: 9, completed: false),  // heavier but not done
  ])

  #expect(summary.exercises.count == 1)
  let squat = summary.exercises.first
  #expect(squat?.name == "深蹲")
  #expect(squat?.topSetWeightKg == 142.5)
  #expect(squat?.topSetReps == 5)
  #expect(squat?.topSetRPE == 8)
}

@Test func makeHistoricalLogsSeedsNoFutureLogs() {
  let startOfTomorrow = Calendar(identifier: .gregorian)
    .startOfDay(for: Date())
    .addingTimeInterval(86_400)
  let logs = StudentDemoSeed.makeHistoricalLogs()
  #expect(!logs.isEmpty)
  #expect(logs.allSatisfy { $0.loggedAt < startOfTomorrow })
}

@MainActor
@Test func todayWorkoutDistinguishesMissingPlanFromRestDay() async {
  let viewModel = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore()),
    logs: InMemoryStudentTrainingLogRepository()
  )

  await viewModel.load(date: Date(), studentID: StudentDemoSeed.studentID)

  #expect(viewModel.state == .noPlan)
}

@MainActor
@Test func todayWorkoutRendersHandedOffPlanWhileRefreshingProjection() async throws {
  let studentID = StudentDemoSeed.studentID
  let now = try Date("2026-01-20T12:00:00Z", strategy: .iso8601)
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
  let plan = StudentDemoSeed.makePlanView(today: now, selectedCalendar: calendar)
  let plans = GatedStudentPlanRepository(plan: plan)
  let logs = SnapshotCountingTrainingLogRepository()
  let e1rm = SnapshotCountingE1RMRepository()
  let viewModel = TodayWorkoutViewModel(
    plans: plans,
    logs: logs,
    e1rm: e1rm,
    calendar: calendar,
    now: { now }
  )

  let loadTask = Task {
    await viewModel.load(
      date: plan.days[0].date,
      studentID: studentID,
      preloadedPlan: plan
    )
  }
  await plans.waitUntilFetchStarted()
  for _ in 0..<100 {
    if case .loaded = viewModel.state { break }
    await Task.yield()
  }

  let renderedDayID: UUID?
  if case .loaded(let day, _) = viewModel.state {
    renderedDayID = day.id
  } else {
    renderedDayID = nil
  }
  #expect(await plans.fetchCallCount == 1)
  #expect(renderedDayID == plan.days[0].id)

  await plans.open()
  await loadTask.value

  let fetchedRanges = await logs.fetchedRanges
  let historyRange = TodayWorkoutViewModel.lastWeightHistoryRange(before: plan.days[0].date)
  // Published Jan 13, recommended Jan 17–24: the plan window includes
  // quick-log dates from publication, with one day of padding on each end.
  let lowerBound = try Date("2026-01-12T00:00:00Z", strategy: .iso8601)
  let upperBound = try Date("2026-01-25T00:00:00Z", strategy: .iso8601)
  let expectedPlanRange = lowerBound...upperBound
  #expect(fetchedRanges.count == 2)
  #expect(fetchedRanges.filter { $0 == historyRange }.count == 1)
  #expect(fetchedRanges.filter { $0 == expectedPlanRange }.count == 1)
  #expect(
    await e1rm.historyFetchCallCount
      == Set(plan.days[0].exercises.map(\.exercise.id)).count
  )
}

@MainActor
@Test func todayWorkoutAppliesRefreshedPlanWhenItDiffersFromHandoff() async {
  let studentID = StudentDemoSeed.studentID
  let handedOffPlan = StudentDemoSeed.makePlanView()
  let refreshedDay = handedOffPlan.days[0].replacingCompletion(
    completedAt: handedOffPlan.days[0].date,
    source: "auto"
  )
  let refreshedPlan = StudentPlanView(
    cycleID: handedOffPlan.cycleID,
    weekIndex: handedOffPlan.weekIndex,
    startDate: handedOffPlan.startDate,
    endDate: handedOffPlan.endDate,
    planKind: handedOffPlan.planKind,
    totalShiftDays: handedOffPlan.totalShiftDays,
    latestShiftCreatedAt: handedOffPlan.latestShiftCreatedAt,
    days: [refreshedDay] + handedOffPlan.days.dropFirst()
  )
  let plans = GatedStudentPlanRepository(plan: refreshedPlan)
  await plans.open()
  let viewModel = TodayWorkoutViewModel(
    plans: plans,
    logs: InMemoryStudentTrainingLogRepository()
  )

  await viewModel.load(
    date: handedOffPlan.days[0].date,
    studentID: studentID,
    preloadedPlan: handedOffPlan
  )

  guard case .loaded(let day, _) = viewModel.state else {
    Issue.record("Expected refreshed plan content to be loaded")
    return
  }
  #expect(await plans.fetchCallCount == 1)
  #expect(day.completedAt == refreshedDay.completedAt)
}

@MainActor
@Test func todayWorkoutKeepsHandedOffPlanWhenRefreshFails() async {
  let studentID = StudentDemoSeed.studentID
  let plan = StudentDemoSeed.makePlanView()
  let viewModel = TodayWorkoutViewModel(
    plans: ThrowingStudentPlanRepository { TestError() },
    logs: InMemoryStudentTrainingLogRepository()
  )

  await viewModel.load(
    date: plan.days[0].date,
    studentID: studentID,
    preloadedPlan: plan
  )

  guard case .loaded(let day, _) = viewModel.state else {
    Issue.record("Expected handed-off plan to remain visible after refresh failure")
    return
  }
  #expect(day.id == plan.days[0].id)
}

@MainActor
@Test func selectingAnotherSequenceDayReusesThePlanLogSnapshot() async throws {
  let studentID = StudentDemoSeed.studentID
  let now = try Date("2026-01-20T12:00:00Z", strategy: .iso8601)
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
  let plan = StudentDemoSeed.makePlanView(today: now, selectedCalendar: calendar)
  let logs = SnapshotCountingTrainingLogRepository()
  let viewModel = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(
      store: TestStudentPlanStore(seed: [studentID: plan])
    ),
    logs: logs,
    calendar: calendar,
    now: { now }
  )

  await viewModel.load(dayID: plan.days[0].id, studentID: studentID)
  await viewModel.load(dayID: plan.days[1].id, studentID: studentID)

  // Switching sequence days reuses the same publication-inclusive snapshot.
  let lowerBound = try Date("2026-01-12T00:00:00Z", strategy: .iso8601)
  let upperBound = try Date("2026-01-25T00:00:00Z", strategy: .iso8601)
  let expectedPlanRange = lowerBound...upperBound
  #expect(await logs.fetchedRanges.filter { $0 == expectedPlanRange }.count == 1)
  guard case .loaded(let selectedDay, _) = viewModel.state else {
    Issue.record("Expected selected sequence day")
    return
  }
  #expect(selectedDay.id == plan.days[1].id)
}

@MainActor
@Test func invalidSelectedDayFallsBackToSequenceCursor() async throws {
  let studentID = StudentDemoSeed.studentID
  let plan = StudentDemoSeed.makePlanView()
  let expectedCursor = try #require(StudentPlanSequence.cursorDay(in: plan))
  let viewModel = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(
      store: TestStudentPlanStore(seed: [studentID: plan])
    ),
    logs: InMemoryStudentTrainingLogRepository()
  )

  await viewModel.load(dayID: UUID(), studentID: studentID)

  guard case .loaded(let selectedDay, _) = viewModel.state else {
    Issue.record("Expected cursor workout instead of a rest state")
    return
  }
  #expect(selectedDay.id == expectedCursor.id)
}

@MainActor
@Test func completionMutationsFetchAndPropagateOneProjectionEach() async throws {
  let studentID = StudentDemoSeed.studentID
  let plan = StudentDemoSeed.makePlanView()
  let cursorID = try #require(StudentPlanSequence.cursorDay(in: plan)?.id)
  let plans = CompletionProjectionCountingRepository(plan: plan)
  let viewModel = TodayWorkoutViewModel(
    plans: plans,
    logs: InMemoryStudentTrainingLogRepository()
  )
  await viewModel.load(dayID: cursorID, studentID: studentID)

  #expect(await viewModel.completeCurrentDay())
  #expect(await plans.refreshCount == 1)
  #expect(viewModel.planProjection?.days.first { $0.id == cursorID }?.completedAt != nil)

  #expect(await viewModel.undoCurrentDayCompletion())
  #expect(await plans.refreshCount == 2)
  #expect(viewModel.planProjection?.days.first { $0.id == cursorID }?.completedAt == nil)
  #expect(viewModel.completionRevision == 2)
}

private actor CompletionProjectionCountingRepository: StudentPlanRepository {
  private var plan: StudentPlanView
  private(set) var refreshCount = 0

  init(plan: StudentPlanView) {
    self.plan = plan
  }

  func fetchCurrentPlan(studentID: UUID) async throws -> StudentPlanView? {
    plan
  }

  func refreshCurrentPlan(studentID: UUID) async throws -> StudentPlanView? {
    refreshCount += 1
    return plan
  }

  func fetchCycleDays(studentID: UUID) async throws -> [StudentPlanDay] {
    plan.days
  }

  func completeDay(id: UUID, studentID: UUID) async throws -> PlanDayCompletion {
    let completedAt = Date(timeIntervalSince1970: 2_000_000_000)
    replaceDay(id: id, completedAt: completedAt, source: "manual")
    return PlanDayCompletion(
      id: UUID(),
      dayID: id,
      studentID: studentID,
      source: "manual",
      completedAt: completedAt
    )
  }

  func undoDayCompletion(id: UUID, studentID: UUID) async throws {
    replaceDay(id: id, completedAt: nil, source: nil)
  }

  private func replaceDay(id: UUID, completedAt: Date?, source: String?) {
    plan = StudentPlanView(
      cycleID: plan.cycleID,
      weekIndex: plan.weekIndex,
      startDate: plan.startDate,
      endDate: plan.endDate,
      planKind: plan.planKind,
      publishedAt: plan.publishedAt,
      totalShiftDays: plan.totalShiftDays,
      latestShiftCreatedAt: plan.latestShiftCreatedAt,
      days: plan.days.map { day in
        day.id == id
          ? day.replacingCompletion(completedAt: completedAt, source: source)
          : day
      }
    )
  }
}

private actor GatedStudentPlanRepository: StudentPlanRepository {
  private let plan: StudentPlanView?
  private var isOpen = false
  private var fetchStarted = false
  private var gateWaiters: [CheckedContinuation<Void, Never>] = []
  private var fetchStartWaiters: [CheckedContinuation<Void, Never>] = []
  private(set) var fetchCallCount = 0

  init(plan: StudentPlanView?) {
    self.plan = plan
  }

  func fetchCurrentPlan(studentID: UUID) async throws -> StudentPlanView? {
    fetchCallCount += 1
    fetchStarted = true
    for waiter in fetchStartWaiters { waiter.resume() }
    fetchStartWaiters = []
    if !isOpen {
      await withCheckedContinuation { gateWaiters.append($0) }
    }
    return plan
  }

  func fetchDay(studentID: UUID, date: Date) async throws -> StudentPlanDay? {
    plan?.days.first { $0.date == date }
  }

  func fetchCycleDays(studentID: UUID) async throws -> [StudentPlanDay] {
    plan?.days ?? []
  }

  func waitUntilFetchStarted() async {
    if fetchStarted { return }
    await withCheckedContinuation { fetchStartWaiters.append($0) }
  }

  func open() {
    isOpen = true
    for waiter in gateWaiters { waiter.resume() }
    gateWaiters = []
  }
}

private actor SnapshotCountingTrainingLogRepository: StudentTrainingLogRepository {
  var beforeReading: (@Sendable () async -> Void)?

  init(beforeReading: (@Sendable () async -> Void)? = nil) {
    self.beforeReading = beforeReading
  }

  private(set) var fetchedRanges: [ClosedRange<Date>] = []

  func recordSet(_ log: StudentSetLog) async throws -> StudentSetLog {
    log
  }

  func fetchLogs(
    studentID: UUID,
    in dateRange: ClosedRange<Date>
  ) async throws -> [StudentSetLog] {
    await beforeReading?()
    fetchedRanges.append(dateRange)
    return []
  }

  func fetchLogsForExercise(
    studentID: UUID,
    planExerciseID: UUID
  ) async throws -> [StudentSetLog] {
    []
  }
}

private actor SnapshotCountingE1RMRepository: E1RMRepository {
  private(set) var historyFetchCallCount = 0

  func recordPoint(_ point: E1RMHistoryPoint) async throws {}

  func upsertPoint(_ point: E1RMHistoryPoint) async throws -> E1RMHistoryPoint {
    point
  }

  func updatePointConfidence(
    studentId: UUID,
    pointIDs: Set<UUID>,
    confidence: E1RMConfidence
  ) async throws {}

  func replaceHistory(
    studentId: UUID,
    with points: [E1RMHistoryPoint],
    weightBaselines: [E1RMWeightBaseline],
    prEvents: [PRBreakthroughEvent]
  ) async throws {}

  func historySnapshot(
    studentId: UUID,
    exerciseIds: [UUID]
  ) async throws -> E1RMHistorySnapshot {
    E1RMHistorySnapshot(history: [:], revision: 0)
  }

  func replaceHistory(
    studentId: UUID,
    with points: [E1RMHistoryPoint],
    weightBaselines: [E1RMWeightBaseline],
    prEvents: [PRBreakthroughEvent],
    ifUnchangedSince revision: UInt64
  ) async throws -> Bool {
    true
  }

  func fetchHistory(
    studentId: UUID,
    exerciseId: UUID
  ) async throws -> [E1RMHistoryPoint] {
    historyFetchCallCount += 1
    return []
  }

  func fetchHistory(
    studentId: UUID,
    exerciseIds: [UUID]
  ) async throws -> [UUID: [E1RMHistoryPoint]] {
    [:]
  }

  func fetchHistory(
    studentId: UUID,
    family: LiftFamily
  ) async throws -> [E1RMHistoryPoint] {
    []
  }

  func maxBefore(
    studentId: UUID,
    exerciseId: UUID,
    before: Date,
    excludingSetLogId: UUID?
  ) async throws -> Double? {
    nil
  }

  func recordWeightBaseline(
    _ candidate: E1RMWeightBaseline
  ) async throws -> E1RMWeightBaseline? {
    nil
  }

  func fetchWeightBaseline(
    studentId: UUID,
    family: LiftFamily
  ) async throws -> E1RMWeightBaseline? {
    nil
  }

  func fetchWeightBaselines(studentId: UUID) async throws -> [E1RMWeightBaseline] {
    []
  }

  func recordPR(_ event: PRBreakthroughEvent) async throws {}

  func recordPRIfAbsent(
    _ event: PRBreakthroughEvent,
    forSetLogId setLogId: UUID
  ) async throws -> Bool {
    true
  }

  func fetchPRs(
    studentId: UUID,
    family: LiftFamily
  ) async throws -> [PRBreakthroughEvent] {
    []
  }

  func unacknowledgedPRs(studentId: UUID) async throws -> [PRBreakthroughEvent] {
    []
  }

  func acknowledgePR(eventId: UUID) async throws {}

  func prEvents(studentId: UUID, since: Date) async throws -> [PRBreakthroughEvent] {
    []
  }
}

@MainActor
@Test func todayWorkoutViewModelPersistsEditsToCompletedSet() async throws {
  let studentID = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let store = TestStudentPlanStore(seed: [studentID: plan])
  let logs = InMemoryStudentTrainingLogRepository()
  let viewModel = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: store),
    logs: logs,
    now: { plan.days[0].date.addingTimeInterval(12 * 3_600) }
  )
  await viewModel.load(date: plan.days[0].date, studentID: studentID)

  // Complete the set, then edit the already-completed set and re-save.
  await viewModel.commitSet(rowIndex: 0)
  viewModel.updateReps(rowIndex: 0, reps: 7)
  await viewModel.commitSet(rowIndex: 0)

  await viewModel.load(date: plan.days[0].date, studentID: studentID)
  guard case .loaded(_, let reloaded) = viewModel.state else {
    Issue.record("Expected loaded state after reload")
    return
  }
  #expect(reloaded[0].completed)
  #expect(reloaded[0].actualReps == 7)
}

@MainActor
@Test func todayWorkoutViewModelLoadsRecordsAndReturnsToLoaded() async throws {
  let studentID = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let store = TestStudentPlanStore(seed: [studentID: plan])
  let logs = InMemoryStudentTrainingLogRepository()
  let viewModel = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: store),
    logs: logs,
    now: { plan.days[0].date.addingTimeInterval(12 * 3_600) }
  )

  #expect(viewModel.state == .idle)
  await viewModel.load(date: plan.days[0].date, studentID: studentID)

  guard case .loaded(let day, let drafts) = viewModel.state else {
    Issue.record("Expected loaded state")
    return
  }
  #expect(day == plan.days[0])
  #expect(drafts.count == 3)

  viewModel.updateReps(rowIndex: 0, reps: 4)
  await viewModel.toggleComplete(rowIndex: 0)

  guard case .loaded(_, let recordedDrafts) = viewModel.state else {
    Issue.record("Expected loaded state after recording")
    return
  }
  #expect(recordedDrafts[0].completed)

  let recordedLogs = try await logs.fetchLogsForExercise(
    studentID: studentID,
    planExerciseID: recordedDrafts[0].planExerciseID
  )
  #expect(recordedLogs.count == 1)
  #expect(recordedLogs[0].setIndex == 0)
  #expect(recordedLogs[0].reps == 4)

  await viewModel.load(date: plan.days[0].date, studentID: studentID)
  guard case .loaded(_, let reloadedDrafts) = viewModel.state else {
    Issue.record("Expected loaded state after reload")
    return
  }
  #expect(reloadedDrafts[0].completed)
  #expect(reloadedDrafts[0].actualReps == 4)
}

@MainActor
@Test func todayWorkoutViewModelUpdatesActualWeight() async throws {
  let studentID = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let store = TestStudentPlanStore(seed: [studentID: plan])
  let logs = InMemoryStudentTrainingLogRepository()
  let viewModel = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: store),
    logs: logs,
    now: { plan.days[0].date.addingTimeInterval(12 * 3_600) }
  )

  await viewModel.load(date: plan.days[0].date, studentID: studentID)
  viewModel.updateWeight(rowIndex: 0, weight: 142.5)
  await viewModel.toggleComplete(rowIndex: 0)

  guard case .loaded(_, let drafts) = viewModel.state else {
    Issue.record("Expected loaded state")
    return
  }
  #expect(drafts[0].actualWeight == 142.5)

  let recordedLogs = try await logs.fetchLogsForExercise(
    studentID: studentID,
    planExerciseID: drafts[0].planExerciseID
  )
  #expect(recordedLogs[0].weightKg == 142.5)
}

@MainActor
@Test func todayWorkoutViewModelKeepsWorkoutAndDraftWhenRecordingFails() async throws {
  let studentID = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let store = TestStudentPlanStore(seed: [studentID: plan])
  let viewModel = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: store),
    logs: FailingTrainingLogRepository()
  )

  await viewModel.load(date: plan.days[0].date, studentID: studentID)
  viewModel.updateWeight(rowIndex: 0, weight: 142.5)
  let saved = await viewModel.commitSet(rowIndex: 0)

  guard case .loaded(_, let drafts) = viewModel.state else {
    Issue.record("Expected loaded workout to remain visible")
    return
  }
  #expect(!saved)
  #expect(drafts[0].actualWeight == 142.5)
  #expect(!drafts[0].completed)
  #expect(
    viewModel.actionErrorMessage
      == studentCopy(
        "记录没有保存，请重试。你的输入仍保留在本页。", traditional: "記錄沒有儲存，請重試。你的輸入仍保留在本頁。",
        english: "The log was not saved. Try again. Your entries remain on this page."))
}

@MainActor
@Test func todayWorkoutViewModelExplainsServerRecordingFailure() async throws {
  let studentID = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let store = TestStudentPlanStore(seed: [studentID: plan])
  let viewModel = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: store),
    logs: ServerFailingTrainingLogRepository()
  )

  await viewModel.load(date: plan.days[0].date, studentID: studentID)
  let setLogID = await viewModel.ensureLoggedSetID(rowIndex: 0)

  #expect(setLogID == nil)
  guard case .loaded = viewModel.state else {
    Issue.record("Expected loaded workout to remain visible")
    return
  }
  #expect(
    viewModel.actionErrorMessage
      == studentCopy(
        "服务器暂时无法保存（500），请稍后重试。你的输入仍保留在本页。", traditional: "伺服器暫時無法儲存（500），請稍後重試。你的輸入仍保留在本頁。",
        english:
          "The server could not save (500). Try again later. Your entries remain on this page."))
}

private actor ServerFailingTrainingLogRepository: StudentTrainingLogRepository {
  func recordSet(_ log: StudentSetLog) async throws -> StudentSetLog {
    throw APIError.httpStatus(500, Data(#"{"error":"internal_error"}"#.utf8))
  }

  func fetchLogs(
    studentID: UUID,
    in dateRange: ClosedRange<Date>
  ) async throws -> [StudentSetLog] {
    []
  }

  func fetchLogsForExercise(
    studentID: UUID,
    planExerciseID: UUID
  ) async throws -> [StudentSetLog] {
    []
  }
}

@MainActor
@Test func todayWorkoutViewModelRestoresLoadedWhenRecordingURLCancelled() async {
  let studentID = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let store = TestStudentPlanStore(seed: [studentID: plan])
  let viewModel = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: store),
    logs: ThrowingTrainingLogRepository { URLError(.cancelled) }
  )

  await viewModel.load(date: plan.days[0].date, studentID: studentID)
  await viewModel.toggleComplete(rowIndex: 0)

  guard case .loaded = viewModel.state else {
    Issue.record("Expected loaded state restored, got \(viewModel.state)")
    return
  }
  #expect(viewModel.actionErrorMessage == nil)
}

@MainActor
@Test func todayWorkoutViewModelRestoresLoadedWhenRecordingCancellationError() async {
  let studentID = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let store = TestStudentPlanStore(seed: [studentID: plan])
  let viewModel = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: store),
    logs: ThrowingTrainingLogRepository { CancellationError() }
  )

  await viewModel.load(date: plan.days[0].date, studentID: studentID)
  await viewModel.toggleComplete(rowIndex: 0)

  guard case .loaded = viewModel.state else {
    Issue.record("Expected loaded state restored, got \(viewModel.state)")
    return
  }
  #expect(viewModel.actionErrorMessage == nil)
}

@MainActor
@Test func todayWorkoutViewModelMapsExpiredSessionDuringLoadToLoginMessage() async {
  let viewModel = TodayWorkoutViewModel(
    plans: ThrowingStudentPlanRepository { SessionStateReaderError.authenticationExpired },
    logs: InMemoryStudentTrainingLogRepository()
  )

  await viewModel.load(date: Date(), studentID: UUID())

  #expect(
    viewModel.state
      == .error(
        studentCopy(
          "登录已过期，请重新登录", traditional: "登入已過期，請重新登入",
          english: "Your session has expired. Sign in again")))
}

@MainActor
@Test func todayWorkoutViewModelMapsGenericLoadFailureToRetryMessage() async {
  let viewModel = TodayWorkoutViewModel(
    plans: ThrowingStudentPlanRepository { APIError.httpStatus(500, Data()) },
    logs: InMemoryStudentTrainingLogRepository()
  )

  await viewModel.load(date: Date(), studentID: UUID())

  #expect(
    viewModel.state
      == .error(
        studentCopy(
          "操作失败，请稍后重试", traditional: "操作失敗，請稍後重試", english: "Action failed. Try again later")))
}

@MainActor
@Test func todayWorkoutViewModelMapsExpiredSessionDuringSaveToLoginMessage() async {
  let studentID = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let store = TestStudentPlanStore(seed: [studentID: plan])
  let viewModel = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: store),
    logs: ThrowingTrainingLogRepository { SessionStateReaderError.authenticationExpired }
  )

  await viewModel.load(date: plan.days[0].date, studentID: studentID)
  await viewModel.toggleComplete(rowIndex: 0)

  #expect(
    viewModel.actionErrorMessage
      == studentCopy(
        "登录已过期，请重新登录", traditional: "登入已過期，請重新登入",
        english: "Your session has expired. Sign in again"))
}

@MainActor
@Test func ensureLoggedSetIDKeepsFlushedEditsWithoutCompleting() async throws {
  let studentID = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let store = TestStudentPlanStore(seed: [studentID: plan])
  let viewModel = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: store),
    logs: InMemoryStudentTrainingLogRepository(),
    now: { plan.days[0].date.addingTimeInterval(12 * 3_600) }
  )
  await viewModel.load(date: plan.days[0].date, studentID: studentID)

  // Video-before-complete flow (beta 2026-07-11): the entry sheet flushes the
  // typed numbers, then mints a set-log id for the attachment. The minted log
  // must carry the flushed values, stay incomplete, and survive the rebuild.
  viewModel.updateWeight(rowIndex: 0, weight: 100)
  viewModel.updateReps(rowIndex: 0, reps: 4)
  viewModel.updateRPE(rowIndex: 0, rpe: 9)
  let setLogID = await viewModel.ensureLoggedSetID(rowIndex: 0)

  #expect(setLogID != nil)
  guard case .loaded(_, let drafts) = viewModel.state else {
    Issue.record("Expected loaded state after ensureLoggedSetID")
    return
  }
  #expect(drafts[0].actualWeight == 100)
  #expect(drafts[0].actualReps == 4)
  #expect(drafts[0].actualRPE == 9)
  #expect(!drafts[0].completed)
  #expect(drafts[0].loggedSetID == setLogID)
}

// P0 2026-08-20: sequence progression lets real training run past the plan's
// scheduled calendar. Logs recorded after the scheduled end must still bind to
// the day's drafts — a schedule-clamped fetch window made them vanish.
@MainActor
@Test func todayWorkoutKeepsLogsRecordedAfterScheduledPlanEnd() async throws {
  let studentID = StudentDemoSeed.studentID
  let plan = StudentDemoSeed.makePlanView()
  let store = TestStudentPlanStore(seed: [studentID: plan])
  let lastScheduled = try #require(plan.days.map(\.scheduledDate).max())
  let now = lastScheduled.addingTimeInterval(30 * 86_400)
  let day = plan.days[0]
  let exercise = try #require(day.exercises.first)
  let prescribed = try #require(exercise.prescribedSets.first)
  let lateLog = StudentSetLog(
    id: UUID(),
    studentID: studentID,
    planExerciseID: exercise.id,
    setIndex: prescribed.setIndex,
    loggedAt: now.addingTimeInterval(-3_600),
    weightKg: 123.5,
    reps: 5,
    completed: true
  )
  let viewModel = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: store),
    logs: InMemoryStudentTrainingLogRepository(seed: [lateLog]),
    now: { now }
  )

  await viewModel.load(dayID: day.id, studentID: studentID)

  guard case .loaded(_, let drafts) = viewModel.state else {
    Issue.record("Expected loaded state")
    return
  }
  let draft = try #require(
    drafts.first {
      $0.planExerciseID == exercise.id && $0.prescribed.setIndex == prescribed.setIndex
    }
  )
  #expect(draft.completed)
  #expect(draft.actualWeight == 123.5)
  #expect(draft.loggedSetID == lateLog.id)
}

// spec 080: a coach shift only moves recommended dates forward. A set logged on
// the original schedule before the shift must stay inside the fetch window —
// a window anchored on the shifted dates made it vanish.
@MainActor
@Test func todayWorkoutKeepsLogsRecordedBeforeCoachShift() async throws {
  let studentID = StudentDemoSeed.studentID
  let plan = coachShiftedPlan(StudentDemoSeed.makePlanView(), byDays: 5)
  let store = TestStudentPlanStore(seed: [studentID: plan])
  let day = plan.days[0]
  let exercise = try #require(day.exercises.first)
  let prescribed = try #require(exercise.prescribedSets.first)
  let earlyLog = StudentSetLog(
    id: UUID(),
    studentID: studentID,
    planExerciseID: exercise.id,
    setIndex: prescribed.setIndex,
    loggedAt: day.scheduledDate.addingTimeInterval(3_600),
    weightKg: 100,
    reps: 5,
    completed: true
  )
  let now = day.date.addingTimeInterval(86_400)
  let viewModel = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: store),
    logs: InMemoryStudentTrainingLogRepository(seed: [earlyLog]),
    now: { now }
  )

  await viewModel.load(dayID: day.id, studentID: studentID)

  guard case .loaded(_, let drafts) = viewModel.state else {
    Issue.record("Expected loaded state")
    return
  }
  let draft = try #require(
    drafts.first {
      $0.planExerciseID == exercise.id && $0.prescribed.setIndex == prescribed.setIndex
    }
  )
  #expect(draft.completed)
  #expect(draft.loggedSetID == earlyLog.id)
}

private func coachShiftedPlan(_ seeded: StudentPlanView, byDays offset: Int) -> StudentPlanView {
  StudentPlanView(
    cycleID: seeded.cycleID,
    weekIndex: seeded.weekIndex,
    startDate: seeded.startDate,
    endDate: seeded.endDate,
    planKind: seeded.planKind,
    publishedAt: seeded.publishedAt,
    totalShiftDays: offset,
    days: seeded.days.map { day in
      StudentPlanDay(
        id: day.id,
        weekNumber: day.weekNumber,
        dayOfWeek: day.dayOfWeek,
        sortOrder: day.sortOrder,
        date: day.scheduledDate,
        shiftedToDate: day.scheduledDate.addingTimeInterval(Double(offset) * 86_400),
        completedAt: day.completedAt,
        completionSource: day.completionSource,
        exercises: day.exercises
      )
    }
  )
}

@MainActor
@Suite struct TodayWorkoutWeekDateTests {
  let student = StudentDemoSeed.studentID
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  let plan: StudentPlanView
  let dates: [Date]

  init() throws {
    let monday = try Date("2026-12-21T00:00:00Z", strategy: .iso8601)
    let week = (0..<7).map { monday.addingTimeInterval(Double($0 * 86_400)) }
    dates = week
    let days = [0, 2, 4].map { index in
      StudentPlanDay(
        id: UUID(), dayOfWeek: index + 1, date: week[index],
        completedAt: index == 0 ? monday : nil, exercises: [])
    }
    plan = StudentPlanView(
      cycleID: UUID(), dateWindow: .init(from: monday, to: nil),
      weekIndex: 1, startDate: monday, days: days)
  }

  func workout(_ session: WeekDateSession) -> TodayWorkoutViewModel {
    let model = TodayWorkoutViewModel(
      plans: session.plans, logs: InMemoryStudentTrainingLogRepository())
    model.weekDates = session
    model.applyPlanProjection(plan)
    return model
  }

  @Test func confirmationPagesToChosenDateAndPushesNextDay() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
    let model = workout(session)
    let next = try Date("2026-12-28T00:00:00Z", strategy: .iso8601)
    let moved = try #require(model.moveTrainingDay(plan.days[1].id, to: next))
    #expect(moved.selectedDayID == plan.days[1].id)
    #expect(model.displayedPlan?.days[1].date == next)
    #expect(model.displayedPlan?.days[2].date == TrainingSequenceLayout.adding(days: 1, to: next))
    #expect(moved.monday == next)
  }

  @Test func crossWeekMoveSelectsChosenWorkoutAndUndoRestoresFirstPosition() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
    let model = workout(session)
    let original = TrainingWeekPosition(selectedDayID: plan.days[1].id, monday: dates[0])
    let monday = try Date("2026-12-28T00:00:00Z", strategy: .iso8601)
    let moved = try #require(
      model.moveTrainingDay(plan.days[2].id, to: monday, position: original))
    #expect(moved.selectedDayID == plan.days[2].id)
    #expect(moved.monday == monday)
    #expect(model.displayedPlan?.days[2].date == monday)
    #expect(
      WeekDateText.summary(from: dates[6], to: monday, locale: .init(identifier: "zh-Hans"))
        == "周日 → 下周一")
    #expect(
      WeekDateText.summary(from: monday, to: dates[6], locale: .init(identifier: "zh-Hans"))
        == "周一 → 上周日")
    let second = model.moveTrainingDay(plan.days[2].id, to: dates[5], position: moved)
    #expect(second?.monday == dates[0])
    #expect(session.undo() == original)
    #expect(model.displayedPlan == plan)
  }

  @Test func undoAndMoveBackDiscardLocalChanges() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
    let model = workout(session)
    let day = plan.days[1].id
    model.moveTrainingDay(day, to: dates[3])
    #expect(model.displayedPlan?.days[1].date == dates[3])
    #expect(model.displayedPlan?.days[1].coachDate == dates[2])
    session.undo()
    #expect(model.displayedPlan == plan)
    model.moveTrainingDay(day, to: dates[3])
    model.moveTrainingDay(day, to: dates[2])
    #expect(!session.canUndo)
    #expect(try await plans.fetchCurrentPlan(studentID: student) == plan)
  }
}

extension TodayWorkoutWeekDateTests {
  @Test(.timeLimit(.minutes(2)))
  func mergesForFiveSecondsAndSendsOneMessageAfterSuccess() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
    var messages = [String]()
    session.coach = ActiveCoachContext(coachID: UUID(), coachDisplayName: "Chen")
    let delivered = AsyncStream<Void>.makeStream()
    session.send = { text, _ in
      messages.append(text)
      delivered.continuation.finish()
    }
    let model = workout(session)
    model.moveTrainingDay(plan.days[1].id, to: dates[3])
    model.moveTrainingDay(plan.days[2].id, to: dates[5])
    #expect(session.canUndo)
    #expect(messages.isEmpty)
    // Pause synchronously. A busy MainActor may resume a four-second sleep after the deadline.
    session.setPressing(true)
    try await Task.sleep(for: .seconds(5.1))
    #expect(try await plans.fetchCurrentPlan(studentID: student) == plan)
    #expect(messages.isEmpty)
    #expect(session.canUndo)
    session.setPressing(false)
    // The timer starts a separate asynchronous write. Await delivery, not a guessed latency.
    for await _ in delivered.stream {}
    #expect(messages.count == 1)
    #expect(messages.first?.contains("D2") == true)
    #expect(messages.first?.contains("D3") == true)
    #expect(messages.first?.contains("D1") == false)
    #expect(try await plans.fetchCurrentPlan(studentID: student)?.days[2].date == dates[5])
    #expect(!session.canUndo)
  }
}

extension TodayWorkoutWeekDateTests {
  @Test func coldLaunchCommitsWithoutOpeningWorkoutThenRetriesOnlyChat() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let coach = ActiveCoachContext(coachID: UUID(), coachDisplayName: "Chen")
    var attempts = [String]()
    do {
      let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
      session.coach = coach
      workout(session).moveTrainingDay(plan.days[1].id, to: dates[3])
    }
    let restored = WeekDateSession(studentID: student, plans: plans, directory: directory)
    #expect(!restored.canUndo)
    #expect(restored.preview(plan).days[1].date == dates[3])
    restored.coach = coach
    restored.send = { _, client in
      attempts.append(client)
      throw URLError(.timedOut)
    }
    await restored.flush()
    #expect(try await plans.fetchCurrentPlan(studentID: student)?.days[1].date == dates[3])
    let again = WeekDateSession(studentID: student, plans: plans, directory: directory)
    again.coach = coach
    again.send = { _, client in attempts.append(client) }
    await again.flush()
    await again.flush()
    #expect(attempts.count == 2)
    #expect(Set(attempts).count == 1)
  }

  @Test(arguments: [409, 0])
  func conflictOrNetworkFailureRestoresOriginalWithoutChat(status: Int) async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let requests = WeekDateRequests()
    let api = APIClient(environment: ["MEETPR_API_BASE_URL": "https://api.test"]) { request in
      await requests.record(request)
      if status == 0 { throw URLError(.timedOut) }
      return APIResponse(data: Data(), statusCode: status)
    }
    let plans = BackendStudentPlanRepository(
      api: api, session: WeekDateAccount(), cache: StudentPlanCache(directory: directory))
    let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
    session.coach = ActiveCoachContext(coachID: UUID(), coachDisplayName: "Chen")
    session.send = { _, _ in Issue.record("Uncommitted changes reached chat") }
    let model = workout(session)
    let origin = TrainingWeekPosition(selectedDayID: plan.days[2].id, monday: dates[0])
    var position = origin
    let next = TrainingSequenceLayout.adding(days: 7, to: dates[0])
    model.openDateCalendar(on: dates[2], position: position) { position = $0 }
    session.calendar?.choose(next)
    session.confirmCalendar()
    #expect(position == TrainingWeekPosition(selectedDayID: plan.days[1].id, monday: next))
    #expect(model.displayedPlan?.days[1].date == next)
    await session.flush()
    #expect(model.displayedPlan == plan)
    #expect(position == origin)
    #expect(
      session.notice
        == StudentStrings.localized(status == 409 ? .weekDatesConflict : .weekDatesFailure))
    let writes = await requests.writes
    #expect(writes.count == (status == 409 ? 1 : 2))
    #expect(writes.first == writes.last)
    #expect(await requests.refreshes == (status == 409 ? 1 : 0))
    let restored = WeekDateSession(studentID: student, plans: plans, directory: directory)
    #expect(restored.preview(plan) == plan)
  }
}

extension TodayWorkoutWeekDateTests {
  @Test func nextPlanWarningKeepsEarlierUndoButtonActionable() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
    let model = workout(session)
    model.moveTrainingDay(plan.days[1].id, to: dates[3])
    session.blockedByNextPlan()
    let toast = WeekDateToast(session: session, dockTop: nil, ringVisible: false)
    _ = try toast.inspect().find(text: StudentStrings.localized(.weekDatesNextPlan))
    try toast.inspect().find(ViewType.Button.self).tap()
    #expect(!session.canUndo)
    #expect(model.displayedPlan == plan)
  }

  @Test func messageUsesPlanOrdinalsAndStudentLanguage() throws {
    let second = StudentPlanDay(id: UUID(), weekNumber: 3, date: dates[2], exercises: [])
    let first = StudentPlanDay(
      id: UUID(), weekNumber: 2, dayOfWeek: 7, date: dates[1], exercises: [])
    let friday = StudentPlanDay(
      id: UUID(), weekNumber: 2, dayOfWeek: 4, date: dates[0], exercises: [])
    let saturday = StudentPlanDay(
      id: UUID(), weekNumber: 2, dayOfWeek: 5, date: dates[0], exercises: [])
    let page = TrainingSequenceLayout.page(
      days: [second, first, friday, saturday], selectedDayID: nil)
    let changes = [
      WeekDateChange(dayID: first.id, from: dates[1], target: dates[2]),
      WeekDateChange(dayID: second.id, from: dates[2], target: dates[3]),
    ]
    let message = WeekDateText.message(
      days: page.days, changes: changes, locale: Locale(identifier: "zh-Hans"))
    #expect(message == "我调整了训练日期\nW2D3 周二 12/22 → 周三 12/23\nW3D1 周三 12/23 → 周四 12/24")
    let one = WeekDateText.message(
      days: page.days, changes: [changes[0]], locale: Locale(identifier: "zh-Hans"))
    #expect(one == "我调整了 W2 的训练日期\nD3 周二 12/22 → 周三 12/23")
  }

  @Test func legacyBatchKeepsClientIDAndOnlySubmitsUnsavedDates() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let coach = ActiveCoachContext(coachID: UUID(), coachDisplayName: "Chen")
    let id = UUID()
    let old: [String: Any] = [
      "id": id.uuidString, "planID": plan.cycleID.uuidString, "week": 1, "saved": false,
      "coachID": coach.coachID.uuidString, "text": "W1 D2",
      "changes": [
        [
          "dayID": plan.days[1].id.uuidString, "number": 2,
          "from": dates[2].timeIntervalSinceReferenceDate,
          "target": dates[3].timeIntervalSinceReferenceDate,
        ]
      ],
    ]
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let file = directory.appending(path: "week-dates-\(student).json")
    try JSONSerialization.data(withJSONObject: [old]).write(to: file)
    var sent: [String] = []
    for _ in 0..<2 {
      let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
      session.coach = coach
      session.send = { text, client in sent.append(text + client) }
      #expect(!session.canUndo)
      await session.flush()
    }
    #expect(try await plans.fetchCurrentPlan(studentID: student)?.days[1].date == dates[3])
    #expect(sent == ["W1 D2ios-" + id.uuidString.lowercased()])
  }

  @Test func twoMovesAcrossPlanWeeksSendOneMessageAndUpdateEntirePlan() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let last = StudentPlanDay(id: UUID(), weekNumber: 2, date: dates[4], exercises: [])
    let mixed = StudentPlanView(
      cycleID: plan.cycleID, dateWindow: plan.dateWindow, weekIndex: 1, startDate: dates[0],
      days: [plan.days[0], plan.days[1], last])
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: mixed]))
    let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
    let model = workout(session)
    model.applyPlanProjection(mixed)
    session.coach = ActiveCoachContext(coachID: UUID(), coachDisplayName: "Chen")
    var sent: [String] = []
    session.send = { text, _ in sent.append(text) }
    model.moveTrainingDay(plan.days[1].id, to: dates[3])
    let position = TrainingWeekPosition(selectedDayID: plan.days[1].id, monday: dates[0])
    let next = try Date("2026-12-28T00:00:00Z", strategy: .iso8601)
    let moved = model.moveTrainingDay(last.id, to: next, position: position, allowSelection: false)
    #expect(moved?.monday == next)
    #expect(moved?.selectedDayID == plan.days[1].id)
    #expect(session.canUndo)
    #expect(sent.isEmpty)
    session.turnedCalendarPage()
    #expect(!session.canUndo)
    await session.flush()
    try #require(sent.count == 1)
    #expect(sent[0].contains("\nW1D2 "))
    #expect(sent[0].contains("\nW2D1 "))
    #expect(model.displayedPlan?.days.map(\.date) == [dates[0], dates[3], next])
    #expect(try await plans.fetchCurrentPlan(studentID: student) == model.displayedPlan)
  }
}

private actor WeekDateRequests {
  var refreshes = 0
  var writes: [Data] = []

  func record(_ request: URLRequest) {
    if let body = request.httpBody, request.httpMethod == "PUT" { writes.append(body) }
    if request.url?.path.hasSuffix("/plan-handoff") == true { refreshes += 1 }
  }
}

private struct WeekDateAccount: SessionStateReader {
  func currentUser() async throws -> User { StudentDemoSeed.coachedStudent }
  func accessToken() async throws -> String { "fixture" }
}

extension TodayWorkoutWeekDateTests {
  @Test(arguments: [true, false])
  func weekChangeOrBackgroundCommitsImmediately(leavesWeek: Bool) async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
    let model = workout(session)
    model.moveTrainingDay(plan.days[1].id, to: dates[3])
    #expect(session.canUndo)
    if leavesWeek {
      session.turnedCalendarPage()
    } else {
      session.enteredBackground()
    }
    #expect(!session.canUndo)
    await session.flush()
    #expect(try await plans.fetchCurrentPlan(studentID: student)?.days[1].date == dates[3])
    #expect(session.notice == StudentStrings.localized(.weekDatesSaved))
  }
}

extension TodayWorkoutWeekDateTests {
  @Test func delayedPlanDetailCannotOverwriteAConfirmedMove() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let planID = plan.cycleID
    let dayID = plan.days[1].id
    let started = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    let api = APIClient(environment: ["MEETPR_API_BASE_URL": "https://api.test"]) { request in
      if request.httpMethod == "PUT" {
        return APIResponse(
          data: Data(
            """
            {"days":[{"day_id":"\(dayID)","date":"2026-12-24",
            "coach_date":"2026-12-23"}],
            "date_window":{"from":"2026-12-25","to":null}}
            """.utf8), statusCode: 200)
      }
      guard request.url?.path.lowercased().hasSuffix(planID.uuidString.lowercased()) == true else {
        return APIResponse(data: Data(#"{"exercises":[]}"#.utf8), statusCode: 200)
      }
      started.continuation.finish()
      for await _ in release.stream {}
      return APIResponse(
        data: Data(
          """
          {"id":"\(planID)","trainee_id":"\(StudentDemoSeed.studentID)","name":"Cycle",
          "start_date":"2026-12-21","end_date":"2026-12-27","plan_weeks":1,
          "source":"coach","status":"published","created_at":"2026-12-20T12:00:00Z",
          "updated_at":"2026-12-20T12:00:00Z",
          "days":[{"id":"\(dayID)","plan_id":"\(planID)","day_of_week":3,
          "week_number":1,"sort_order":1,"exercises":[]}],
          "date_window":{"from":"2026-12-23","to":null}}
          """.utf8), statusCode: 200)
    }
    let cache = StudentPlanCache(directory: directory)
    let plans = BackendStudentPlanRepository(
      api: api, session: WeekDateAccount(), cache: cache,
      catalogCache: ExerciseCatalogCache(directory: directory))
    let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
    let model = workout(session)
    async let pending = plans.fetchPlan(id: planID, studentID: student)
    for await _ in started.stream {}
    model.moveTrainingDay(dayID, to: dates[3])
    await session.flush()
    release.continuation.finish()
    let response = try await pending
    #expect(response?.days.first?.date == dates[3])
    #expect(response?.dateWindow?.from == dates[4])
    #expect(await cache.loadPlan(id: planID, studentID: student)?.days.first?.date == dates[3])
    let newer = try await plans.fetchPlan(id: planID, studentID: student)
    #expect(newer?.dateWindow?.from == dates[2])
    #expect(newer?.days.first?.date == dates[2])
  }
}

extension TodayWorkoutWeekDateTests {
  @Test func delayedLogReadCannotOverwriteConfirmedDatesOnLaunch() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = TestStudentPlanStore(seed: [student: plan])
    let plans = InMemoryStudentPlanRepository(store: store)
    let started = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    let logs = SnapshotCountingTrainingLogRepository {
      started.continuation.finish()
      for await _ in release.stream {}
    }
    let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
    let model = TodayWorkoutViewModel(plans: plans, logs: logs)
    model.weekDates = session
    session.workout = model
    let day = plan.days[1].id
    session.move(day, to: dates[3], in: plan)
    async let loading: Void = model.load(dayID: day, studentID: student)
    for await _ in started.stream {}
    await session.flush()
    release.continuation.finish()
    await loading
    #expect(model.displayedPlan?.days[1].date == dates[3])
    #expect(model.currentDay?.date == dates[3])
    await store.savePublishedProjection(plan, forStudent: student)
    await model.load(dayID: day, studentID: student)
    #expect(model.displayedPlan?.days[1].date == dates[2])
  }

  @Test(arguments: [true, false])
  func conflictReplacesInactivePlan(hasReplacement: Bool) async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = TestStudentPlanStore()
    let plans = InMemoryStudentPlanRepository(store: store)
    let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
    let model = workout(session)
    await model.load(dayID: nil, studentID: student)
    model.applyPlanProjection(plan)
    model.moveTrainingDay(plan.days[1].id, to: dates[3])
    let replacement = StudentPlanView(
      cycleID: UUID(), weekIndex: 1, startDate: dates[0], days: plan.days)
    if hasReplacement { await store.savePublishedProjection(replacement, forStudent: student) }
    await session.flush()
    // Loading the replacement's history can outlive the transient conflict toast.
    // conflictOrNetworkFailureRestoresOriginalWithoutChat checks its exact wording.
    #expect(session.failure)
    #expect(model.displayedPlan?.cycleID == (hasReplacement ? replacement.cycleID : nil))
    #expect(model.displayedPlan?.dateWindow == nil)
  }
}

private struct WaitingWeekDateProfile: OnboardingProfileReading {
  let gate: GatedStudentPlanRepository
  func fetchProfile(studentId: UUID) async throws -> OnboardingProfile? {
    _ = try await gate.fetchCurrentPlan(studentID: studentId)
    return nil
  }
}

extension TodayWorkoutWeekDateTests {
  @Test func delayedProfilePreservesConfirmedDatesInHandoff() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let gate = GatedStudentPlanRepository(plan: nil)
    let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
    let model = TodayWorkoutViewModel(
      plans: plans, logs: InMemoryStudentTrainingLogRepository(),
      onboarding: WaitingWeekDateProfile(gate: gate))
    model.weekDates = session
    session.workout = model
    let day = plan.days[1].id
    session.move(day, to: dates[3], in: plan)
    async let loading: Void = model.load(dayID: day, studentID: student, preloadedPlan: plan)
    await gate.waitUntilFetchStarted()
    await session.flush()
    await gate.open()
    await loading
    #expect(model.currentDay?.date == dates[3])
  }

  @Test func conflictOnSamePlanKeepsSelectedNonDefaultDay() async throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = TestStudentPlanStore(seed: [student: plan])
    let plans = InMemoryStudentPlanRepository(store: store)
    let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
    let model = workout(session)
    let day = plan.days[2].id
    await model.load(dayID: day, studentID: student)
    #expect(model.currentDay?.id == day)
    model.moveTrainingDay(day, to: dates[5])
    var disabled = plan
    disabled.dateWindow = nil
    await store.savePublishedProjection(disabled, forStudent: student)
    await session.flush()
    #expect(model.currentDay?.id == day)
    #expect(model.displayedPlan?.dateWindow == nil)
    #expect(session.notice == StudentStrings.localized(.weekDatesConflict))
  }
}

extension TodayWorkoutWeekDateTests {
  @Test func messagesDescribeOnlyUniformShiftsOfTheEntireUnfinishedTail() throws {
    let locale = Locale(identifier: "zh-Hans")
    let days = [0, 2, 3, 5].map {
      StudentPlanDay(id: UUID(), weekNumber: 2, dayOfWeek: $0 + 1, date: dates[$0], exercises: [])
    }
    let page = TrainingSequenceLayout.page(days: days, selectedDayID: nil)
    func message(_ offsets: [Int]) -> String {
      let changes = zip(days, offsets).map { day, offset in
        WeekDateChange(
          dayID: day.id, from: day.date,
          target: TrainingSequenceLayout.adding(days: offset, to: day.date))
      }
      return WeekDateText.message(days: page.days, changes: changes, locale: locale)
    }
    #expect(message([12, 12, 12, 12]) == "我调整了训练日期\nW2D1 周一 12/21 → 周六 1/2\n后面的训练一起顺延 12 天")
    #expect(message([1, 1, 1]).hasSuffix("后面 2 练跟着往后挪了"))
    #expect(message([3, 3, 4, 4]).hasSuffix("后面 3 练跟着往后挪了"))
    let mixed = message([-1, 1, 1, 2])
    #expect(mixed.split(separator: "\n").count == 5)
    #expect(mixed.contains("D1 周一 12/21 → 周日 12/20"))
    #expect(mixed.contains("D4 周六 12/26 → 周一 12/28"))
    let far = try Date("2027-01-04T00:00:00Z", strategy: .iso8601)
    #expect(WeekDateText.summary(from: dates[0], to: far, locale: locale) == "周一 12/21 → 周一 1/4")
    #expect(WeekDateText.summary(from: far, to: dates[0], locale: locale) == "周一 1/4 → 周一 12/21")
  }
}

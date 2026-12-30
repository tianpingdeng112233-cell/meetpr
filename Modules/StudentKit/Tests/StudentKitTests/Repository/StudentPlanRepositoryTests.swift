import CoreModels
import Foundation
import Networking
import RepositoryContracts
import Testing

@testable import StudentKit

// swiftlint:disable file_length

@Test func studentPlanRepositoryFetchesProjectionAndSlicesDayByIdentity() async throws {
  let studentID = StudentDemoSeed.studentID
  let plan = StudentDemoSeed.makePlanView()
  let repository = InMemoryStudentPlanRepository(
    store: TestStudentPlanStore(seed: [studentID: plan])
  )

  #expect(try await repository.fetchCurrentPlan(studentID: studentID) == plan)
  #expect(
    try await repository.fetchDay(studentID: studentID, dayID: plan.days[0].id)
      == plan.days[0]
  )
  #expect(
    try await repository.fetchCycleDays(studentID: studentID)
      == StudentPlanSequence.orderedDays(in: plan)
  )
}

@Test func manualCompletionAdvancesCursorAndUndoRestoresIt() async throws {
  let studentID = UUID()
  let now = Date(timeIntervalSince1970: 2_000_000_000)
  let plan = sequencePlan()
  let repository = InMemoryStudentPlanRepository(
    store: TestStudentPlanStore(seed: [studentID: plan]),
    now: { now }
  )
  let firstID = try #require(StudentPlanSequence.cursorDay(in: plan)?.id)

  let completion = try await repository.completeDay(id: firstID, studentID: studentID)
  let advanced = try #require(try await repository.fetchCurrentPlan(studentID: studentID))
  #expect(completion.source == "manual")
  #expect(StudentPlanSequence.cursorDay(in: advanced)?.id == plan.days[1].id)

  try await repository.undoDayCompletion(id: firstID, studentID: studentID)
  let restored = try #require(try await repository.fetchCurrentPlan(studentID: studentID))
  #expect(StudentPlanSequence.cursorDay(in: restored)?.id == firstID)
}

@Test func zeroSetDayCanBeCompletedManually() async throws {
  let studentID = UUID()
  let plan = replacingDays(
    in: sequencePlan(),
    with: [
      StudentPlanDay(
        id: UUID(), weekNumber: 1, dayOfWeek: 1, sortOrder: 0,
        date: Date(timeIntervalSince1970: 1_900_000_000), exercises: [])
    ]
  )
  let repository = InMemoryStudentPlanRepository(
    store: TestStudentPlanStore(seed: [studentID: plan])
  )

  let completion = try await repository.completeDay(id: plan.days[0].id, studentID: studentID)
  let completed = try #require(try await repository.fetchCurrentPlan(studentID: studentID))

  #expect(completion.source == "manual")
  #expect(completed.days[0].completionSource == "manual")
  #expect(StudentPlanSequence.cursorDay(in: completed) == nil)
}

@Test func undoRejectsCompletionThatIsNotLatest() async throws {
  let studentID = UUID()
  let now = Date(timeIntervalSince1970: 2_000_000_000)
  let base = sequencePlan()
  let plan = replacingDays(
    in: base,
    with: [
      base.days[0].replacingCompletion(
        completedAt: now.addingTimeInterval(-120), source: "manual"),
      base.days[1].replacingCompletion(
        completedAt: now.addingTimeInterval(-60), source: "manual"),
    ]
  )
  let repository = InMemoryStudentPlanRepository(
    store: TestStudentPlanStore(seed: [studentID: plan]),
    now: { now }
  )

  await #expect(throws: PlanDayCompletionError.notLatestCompletion) {
    try await repository.undoDayCompletion(id: plan.days[0].id, studentID: studentID)
  }
}

@Test(arguments: [0.0, 259_200.0, 601_200.0, 604_799.0])
func undoAllowsLatestCompletionWithinSevenDays(elapsed: TimeInterval) async throws {
  let studentID = UUID()
  let now = Date(timeIntervalSince1970: 2_000_000_000)
  let base = sequencePlan()
  let plan = replacingDays(
    in: base,
    with: [
      base.days[0].replacingCompletion(
        completedAt: now.addingTimeInterval(-elapsed), source: "manual"),
      base.days[1],
    ]
  )
  let repository = InMemoryStudentPlanRepository(
    store: TestStudentPlanStore(seed: [studentID: plan]),
    now: { now }
  )

  try await repository.undoDayCompletion(id: plan.days[0].id, studentID: studentID)
  let restored = try #require(try await repository.fetchCurrentPlan(studentID: studentID))
  #expect(restored.days[0].completedAt == nil)
  #expect(StudentPlanSequence.cursorDay(in: restored)?.id == plan.days[0].id)
}

@Test(arguments: [604_800.0, 604_860.0, 691_200.0])
func undoRejectsCompletionAtOrBeyondSevenDays(elapsed: TimeInterval) async throws {
  let studentID = UUID()
  let now = Date(timeIntervalSince1970: 2_000_000_000)
  let base = sequencePlan()
  let plan = replacingDays(
    in: base,
    with: [
      base.days[0].replacingCompletion(
        completedAt: now.addingTimeInterval(-elapsed), source: "manual"),
      base.days[1],
    ]
  )
  let repository = InMemoryStudentPlanRepository(
    store: TestStudentPlanStore(seed: [studentID: plan]), now: { now }
  )

  await #expect(throws: PlanDayCompletionError.undoWindowPassed) {
    try await repository.undoDayCompletion(id: plan.days[0].id, studentID: studentID)
  }
  #expect(try await repository.fetchCurrentPlan(studentID: studentID) == plan)
}

@Test func recordingEveryPrescribedSlotDoesNotCompleteDayUntilManualCompletion() async throws {
  let studentID = UUID()
  let plan = sequencePlan()
  let day = plan.days[0]
  let exercise = try #require(day.exercises.first)
  let logs = InMemoryStudentTrainingLogRepository()
  let repository = InMemoryStudentPlanRepository(
    store: TestStudentPlanStore(seed: [studentID: plan]),
    now: { Date(timeIntervalSince1970: 2_000_000_000) }
  )

  for index in 0...1 {
    _ = try await logs.recordSet(
      StudentSetLog(
        id: UUID(), studentID: studentID, planExerciseID: exercise.id,
        exerciseID: exercise.exercise.id, setIndex: index, loggedAt: Date(),
        weightKg: 100, reps: 5, rpe: 8, completed: true
      )
    )
  }
  #expect(try await repository.fetchCurrentPlan(studentID: studentID)?.days[0].completedAt == nil)

  let completion = try await repository.completeDay(id: day.id, studentID: studentID)
  let completed = try await repository.fetchCurrentPlan(studentID: studentID)?.days[0]
  #expect(completion.source == "manual")
  #expect(completed?.completionSource == "manual")
}

@Test func failedPrescribedSetDoesNotCompleteDayUntilManualCompletion() async throws {
  let studentID = UUID()
  let plan = sequencePlan()
  let exercise = try #require(plan.days[0].exercises.first)
  let logs = InMemoryStudentTrainingLogRepository()
  let repository = InMemoryStudentPlanRepository(
    store: TestStudentPlanStore(seed: [studentID: plan]),
    now: { Date(timeIntervalSince1970: 2_000_000_000) }
  )

  for (index, failed) in [(0, false), (1, true)] {
    _ = try await logs.recordSet(
      StudentSetLog(
        id: UUID(), studentID: studentID, planExerciseID: exercise.id,
        exerciseID: exercise.exercise.id, setIndex: index, loggedAt: Date(),
        weightKg: 100, reps: 5, rpe: 8, completed: !failed, failed: failed
      )
    )
  }

  #expect(try await repository.fetchCurrentPlan(studentID: studentID)?.days[0].completedAt == nil)

  _ = try await repository.completeDay(id: plan.days[0].id, studentID: studentID)
  #expect(
    try await repository.fetchCurrentPlan(studentID: studentID)?.days[0].completionSource
      == "manual"
  )
}

@Test func undoWindowIgnoresDeviceFourAMBoundary() async throws {
  let studentID = UUID()
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
  let completedAt = try shanghaiDate(2026, 8, 7, hour: 20)
  let beforeCutoffTime = try shanghaiDate(2026, 8, 8, hour: 3, minute: 59)
  let cutoffTime = try shanghaiDate(2026, 8, 8, hour: 4)
  let base = sequencePlan()
  let completedPlan = replacingDays(
    in: base,
    with: [
      base.days[0].replacingCompletion(completedAt: completedAt, source: "manual"),
      base.days[1],
    ]
  )
  let beforeCutoff = InMemoryStudentPlanRepository(
    store: TestStudentPlanStore(seed: [studentID: completedPlan]),
    calendar: calendar,
    now: { beforeCutoffTime }
  )
  let atCutoff = InMemoryStudentPlanRepository(
    store: TestStudentPlanStore(seed: [studentID: completedPlan]),
    calendar: calendar,
    now: { cutoffTime }
  )

  try await beforeCutoff.undoDayCompletion(id: completedPlan.days[0].id, studentID: studentID)
  try await atCutoff.undoDayCompletion(id: completedPlan.days[0].id, studentID: studentID)
  #expect(try await atCutoff.fetchCurrentPlan(studentID: studentID)?.days[0].completedAt == nil)
}

@Test func undoThenRefillingSetRequiresManualCompletionAgain() async throws {
  let studentID = UUID()
  let now = Date(timeIntervalSince1970: 2_000_000_000)
  let base = sequencePlan()
  let plan = replacingDays(in: base, with: [base.days[0]])
  let exercise = try #require(plan.days[0].exercises.first)
  let logs = InMemoryStudentTrainingLogRepository()
  let repository = InMemoryStudentPlanRepository(
    store: TestStudentPlanStore(seed: [studentID: plan]),
    now: { now }
  )

  var recorded: [StudentSetLog] = []
  for index in 0...1 {
    let log = StudentSetLog(
      id: UUID(), studentID: studentID, planExerciseID: exercise.id,
      exerciseID: exercise.exercise.id, setIndex: index,
      loggedAt: now.addingTimeInterval(TimeInterval(index)),
      weightKg: 100, reps: 5, rpe: 8, completed: true
    )
    recorded.append(try await logs.recordSet(log))
  }
  #expect(try await repository.fetchCurrentPlan(studentID: studentID)?.days[0].completedAt == nil)

  _ = try await repository.completeDay(id: plan.days[0].id, studentID: studentID)
  #expect(try await repository.fetchCurrentPlan(studentID: studentID)?.days[0].completedAt != nil)

  try await repository.undoDayCompletion(id: plan.days[0].id, studentID: studentID)
  #expect(try await repository.fetchCurrentPlan(studentID: studentID)?.days[0].completedAt == nil)

  let refill = recorded[1]
  _ = try await logs.recordSet(
    StudentSetLog(
      id: refill.id, studentID: refill.studentID,
      planExerciseID: refill.planExerciseID, exerciseID: refill.exerciseID,
      setIndex: refill.setIndex, loggedAt: refill.loggedAt.addingTimeInterval(1),
      weightKg: refill.weightKg, reps: refill.reps, rpe: refill.rpe,
      completed: true
    )
  )
  #expect(try await repository.fetchCurrentPlan(studentID: studentID)?.days[0].completedAt == nil)

  _ = try await repository.completeDay(id: plan.days[0].id, studentID: studentID)
  #expect(
    try await repository.fetchCurrentPlan(studentID: studentID)?.days[0].completionSource
      == "manual"
  )
}

@Test(arguments: [
  ("NOT_LATEST_COMPLETION", PlanDayCompletionError.notLatestCompletion),
  ("UNDO_WINDOW_PASSED", PlanDayCompletionError.undoWindowPassed),
  ("PLAN_NOT_ACTIVE", PlanDayCompletionError.planNotActive),
  ("NOT_PLAN_STUDENT", PlanDayCompletionError.notPlanStudent),
])
func completionMachineCodesMapToDomain(
  machineCode: String,
  expected: PlanDayCompletionError
) {
  #expect(PlanDayCompletionError(machineCode: machineCode) == expected)
}

@Test func backendExerciseCatalogUsesDiskCopyWhenServerReturnsNotModified() async throws {
  let directory = FileManager.default.temporaryDirectory
    .appending(path: "ExerciseCatalog304Tests-\(UUID().uuidString)", directoryHint: .isDirectory)
  defer { try? FileManager.default.removeItem(at: directory) }
  let exercise = try #require(StudentDemoSeed.makePlanView().days.first?.exercises.first?.exercise)
  let cache = ExerciseCatalogCache(directory: directory)
  try await cache.save(exercises: [exercise], etag: #""catalog-v1""#)
  let api = APIClient(environment: ["MEETPR_API_BASE_URL": "https://api.test"]) { _ in
    APIResponse(data: Data(), statusCode: 304)
  }
  let repository = BackendStudentPlanRepository(
    api: api,
    session: CompletionTestSession(),
    catalogCache: cache
  )

  #expect(try await repository.fetchExerciseCatalog() == [exercise])
}

private func sequencePlan() -> StudentPlanView {
  let exercise = StudentPlanExercise(
    id: UUID(),
    exercise: StudentDemoSeed.makePlanView().days[0].exercises[0].exercise,
    sequenceIndex: 0,
    prescribedSets: [
      PrescribedSet(id: UUID(), setIndex: 0, weightKg: 100, reps: 5, rpe: 8),
      PrescribedSet(id: UUID(), setIndex: 1, weightKg: 100, reps: 5, rpe: 8),
    ]
  )
  let start = Date(timeIntervalSince1970: 1_900_000_000)
  let days = [
    StudentPlanDay(
      id: UUID(), weekNumber: 1, dayOfWeek: 1, sortOrder: 0, date: start, exercises: [exercise]),
    StudentPlanDay(
      id: UUID(), weekNumber: 1, dayOfWeek: 2, sortOrder: 0, date: start.addingTimeInterval(86_400),
      exercises: [exercise]),
  ]
  return StudentPlanView(
    cycleID: UUID(), weekIndex: 1, startDate: start, endDate: days[1].date, days: days)
}

private func shanghaiDate(
  _ year: Int,
  _ month: Int,
  _ day: Int,
  hour: Int,
  minute: Int = 0
) throws -> Date {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
  return try #require(
    calendar.date(
      from: DateComponents(
        timeZone: calendar.timeZone,
        year: year,
        month: month,
        day: day,
        hour: hour,
        minute: minute
      )
    )
  )
}

private func replacingDays(
  in plan: StudentPlanView,
  with days: [StudentPlanDay]
) -> StudentPlanView {
  StudentPlanView(
    cycleID: plan.cycleID,
    weekIndex: plan.weekIndex,
    startDate: plan.startDate,
    endDate: plan.endDate,
    planKind: plan.planKind,
    publishedAt: plan.publishedAt,
    totalShiftDays: plan.totalShiftDays,
    latestShiftCreatedAt: plan.latestShiftCreatedAt,
    days: days
  )
}

private func planDTO(
  id: UUID,
  studentID: UUID,
  publishedAt: Date,
  createdAt: Date
) -> PlanDTO {
  PlanDTO(
    id: id, coachID: UUID(), traineeID: studentID, name: "Cycle",
    startDate: createdAt, endDate: createdAt, planWeeks: 1, source: .coach,
    status: .published, publishedAt: publishedAt, createdAt: createdAt, updatedAt: createdAt
  )
}

private struct CompletionTestSession: SessionStateReader {
  func accessToken() async throws -> String { "token" }
  func currentUser() async throws -> User { throw SessionStateReaderError.missingCurrentUser }
}

@Test func currentTrainingPlanUsesOnlyServerHandoff() async throws {
  let studentID = UUID()
  let api = APIClient(environment: ["MEETPR_API_BASE_URL": "https://api.test"]) { request in
    #expect(request.url?.path == "/students/\(studentID)/plan-handoff")
    #expect(request.httpMethod == "GET")
    return APIResponse(
      data: Data(#"{"current_plan_id":null,"plans":[]}"#.utf8), statusCode: 200)
  }
  let repository = BackendStudentPlanRepository(api: api, session: CompletionTestSession())
  #expect(try await repository.refreshCurrentPlan(studentID: studentID) == nil)
}

@Test func firstRunExactPlanFetchDoesNotFallBackToLatestPublishedPlan() async {
  let planID = UUID()
  let api = APIClient(environment: ["MEETPR_API_BASE_URL": "https://api.test"]) { request in
    #expect(request.url?.path.lowercased() == "/plans/\(planID.uuidString.lowercased())")
    return APIResponse(data: Data(#"{"error":"PLAN_NOT_FOUND"}"#.utf8), statusCode: 404)
  }
  let repo = BackendStudentPlanRepository(api: api, session: CompletionTestSession())
  do {
    _ = try await repo.fetchPlan(id: planID, studentID: UUID())
    Issue.record("An unavailable exact plan must stay unavailable")
  } catch {
    #expect(BackendErrorEnvelope.machineCode(from: error) == "PLAN_NOT_FOUND")
  }
}

@MainActor @Test func lastPrescribedResultCelebratesAndKeepsTheDayEditable() async throws {
  let student = UUID()
  let plan = sequencePlan()
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
    logs: InMemoryStudentTrainingLogRepository())
  await model.load(dayID: nil, studentID: student)
  #expect(await model.commitSet(rowIndex: 0))
  #expect(model.completionPhase == nil)
  #expect(await model.commitSet(rowIndex: 1, failed: true))
  #expect(model.completionPhase == .celebration)
  #expect(model.currentDay?.id == plan.days[0].id)
  #expect(model.currentDay?.completedAt != nil)
  model.addExtraSet(exerciseID: plan.days[0].exercises[0].id)
  #expect(model.currentDrafts?.last?.isExtra == true)
}

@MainActor @Test(arguments: [false, true])
func completedWorkoutEditsRespectFourAM(afterBoundary: Bool) async throws {
  let student = UUID()
  let base = sequencePlan()
  let completedAt = try Date("2026-12-07T03:59:58Z", strategy: .iso8601)
  let instant = completedAt.addingTimeInterval(afterBoundary ? 2 : 1)
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
  let day = base.days[0].replacingCompletion(completedAt: completedAt, source: "manual")
  let plan = replacingDays(in: base, with: [day])
  let logged = StudentSetLog(
    id: UUID(), studentID: student, planExerciseID: day.exercises[0].id, setIndex: 0,
    loggedAt: completedAt, loggedDate: "2026-12-06", weightKg: 100, reps: 5, completed: true)
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
    logs: InMemoryStudentTrainingLogRepository(seed: [logged]), calendar: calendar, now: { instant }
  )
  await model.load(dayID: day.id, studentID: student)
  model.updateWeight(rowIndex: 0, weight: 130)
  #expect(model.currentDrafts?.first?.actualWeight == (afterBoundary ? 100 : 130))
  #expect(await model.commitSet(rowIndex: 0, failed: true) == !afterBoundary)
  model.updateWeight(rowIndex: 1, weight: 130)
  #expect(model.currentDrafts?[1].actualWeight == 130)
  #expect(await model.commitSet(rowIndex: 1, failed: true))
  if afterBoundary { #expect(model.currentDrafts?[1].loggedDate == "2026-12-07") }
  model.addExtraSet(exerciseID: day.exercises[0].id)
  #expect(model.currentDrafts?.contains(where: \.isExtra) == !afterBoundary)
}

@MainActor @Test func pastPartialDayIsSkippedUntilServerSilentlyCompletesIt() async throws {
  let student = UUID()
  let plan = StudentAddedTestPlan.unsettledDemo()
  let previous = plan.days[0]
  let next = plan.days[1]
  let store = TestStudentPlanStore(seed: [student: plan])
  let logs = InMemoryStudentTrainingLogRepository()
  let instant = Date()
  let exercise = try #require(previous.exercises.first)
  _ = try await logs.recordSet(
    StudentSetLog(
      id: UUID(), studentID: student, planExerciseID: exercise.id,
      exerciseID: exercise.exercise.id, setIndex: 0, loggedAt: instant.addingTimeInterval(-86400),
      weightKg: 100, reps: 5, rpe: 7, completed: true))
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: store),
    logs: logs, now: { instant })
  await model.load(dayID: nil, studentID: student)
  #expect(model.currentDay?.id == next.id)
  #expect(model.planDays.first?.completedAt == nil)
  let refreshed = replacingDays(
    in: plan,
    with: plan.days.map { day in
      day.id == previous.id ? day.replacingCompletion(completedAt: instant, source: "silent") : day
    })
  await store.savePublishedProjection(refreshed, forStudent: student)
  #expect(await model.commitSet(rowIndex: 0))
  #expect(model.planDays.first?.completionSource == "silent")
  #expect(model.completionPhase == nil)
  #expect(model.currentDay?.id == next.id)
}

@Test func defaultDaySkipsOnlyEarlierTrainingDaysAcrossPublishedPlans() throws {
  let first = sequencePlan()
  let next = sequencePlan()
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
  let morning = try Date("2026-12-07T04:00:00Z", strategy: .iso8601)
  let before = morning.addingTimeInterval(-1)
  let recorded = [first.days[0].id: before, first.days[1].id: before]
  func cursor(at instant: Date, plans: [StudentPlanView]) -> UUID? {
    StudentPlanSequence.defaultDay(
      in: plans, lastRecordedAt: recorded, now: instant,
      calendar: calendar)?.day.id
  }
  #expect(cursor(at: before, plans: [first, next]) == first.days[0].id)
  #expect(cursor(at: morning, plans: [first, next]) == next.days[0].id)
  #expect(cursor(at: morning, plans: [first]) == first.days[1].id)
}

@Test func completionSendsEditedOverridesAlongsideActualDate() async throws {
  let student = UUID()
  let day = UUID()
  let exercise = UUID()
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let api = APIClient(transport: { request in
    if request.httpMethod == "POST" {
      #expect(request.url?.path == "/plans/days/\(day)/complete")
      let data = try #require(request.httpBody)
      let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
      #expect(body["actual_completion_date"] as? String == "2026-12-07")
      #expect(body["fill_remaining"] as? Bool == true)
      let rows = try #require(body["fill"] as? [[String: Any]])
      #expect(rows.count == 1)
      let row = try #require(rows.first)
      #expect(row["plan_exercise_id"] as? String == exercise.uuidString)
      #expect(row["set_index"] as? Int == 0)
      #expect(row["reps"] as? Int == 5)
      #expect(row["weight_kg"] is NSNull)
      #expect(row["rpe"] as? String == "7.5")
      return APIResponse(
        data: try MeetPRCodec.encoder.encode(
          PlanDayCompletionDTO(
            id: UUID(), planDayID: day, studentID: student, source: "manual", completedAt: Date())),
        statusCode: 200)
    }
    throw URLError(.badURL)
  })
  let plans: any StudentPlanRepository = BackendStudentPlanRepository(
    api: api, session: CompletionTestSession(), cache: StudentPlanCache(directory: directory))
  let result = try await plans.completeDay(
    id: day, studentID: student, actualCompletionDate: "2026-12-07",
    fill: [.init(planExerciseID: exercise, setIndex: 0, weightKg: nil, reps: 5, rpe: 7.5)])
  #expect(result.dayID == day)
}

@Test func setHistoryDecodesFillProvenanceWithoutChangingAssumedHistory() async throws {
  let student = UUID()
  let exercise = UUID()
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let api = APIClient(transport: { request in
    #expect(request.url?.path == "/students/\(student)/sets")
    let logs = ["hold", "silent", nil].enumerated().map { index, source -> [String: Any] in
      [
        "id": UUID().uuidString, "student_id": student.uuidString,
        "plan_exercise_id": exercise.uuidString,
        "set_index": index, "reps": 5, "completed": true, "assumed": true,
        "filled_by": source as Any,
        "logged_at": "2026-12-07T10:00:00Z",
      ]
    }
    return APIResponse(
      data: try JSONSerialization.data(withJSONObject: ["logs": logs]), statusCode: 200)
  })
  let logs = BackendStudentTrainingLogRepository(
    api: api, session: CompletionTestSession(),
    cache: TrainingLogCache(directory: directory))
  let records = try await logs.fetchLogs(
    studentID: student, in: Date()...Date().addingTimeInterval(1))
  #expect(records.map(\.filledBy) == ["hold", "silent", nil])
  #expect(records.allSatisfy { $0.assumed })
}

@MainActor @Test func holdPreservesCheckedRowsAndUndoRemovesOnlyFilledRows() async throws {
  let student = UUID()
  let plan = sequencePlan()
  let logs = InMemoryStudentTrainingLogRepository()
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
    logs: logs)
  await model.load(dayID: nil, studentID: student)
  #expect(await model.commitSet(rowIndex: 0, failed: true))
  model.updateWeight(rowIndex: 1, weight: 130)
  #expect(await model.completeCurrentDay())
  let rows = try #require(model.currentDrafts)
  #expect(rows[0].failed)
  #expect(rows[1].filledBy == "hold" && rows[1].actualWeight == 130)
  #expect(rows[1].completed && rows[1].assumed)
  let ordinary = try await logs.fetchLogs(
    studentID: student, in: Date.distantPast...Date.distantFuture)
  #expect(ordinary.count == 1)
  #expect(await model.undoCurrentDayCompletion())
  #expect(model.currentDrafts?[0].failed == true)
  #expect(model.currentDrafts?[1].hasSavedRecord == false)
  #expect(model.currentDay?.id == plan.days.first?.id)
}

@Test func finishTitleMatchesInAllLanguages() {
  for (language, title) in [
    ("en", "Finish today's workout"), ("zh-Hans", "完成今日训练"), ("zh-Hant", "完成今日訓練"),
  ] {
    let locale = Locale(identifier: language)
    #expect(StudentStrings.fixtureName(.finishToday, locale: locale) == title)
  }
}

@Test func finishLaterSendsCompleteWithNoFillBody() async throws {
  let student = UUID()
  let day = UUID()
  let api = APIClient(transport: { request in
    #expect(request.httpMethod == "POST")
    #expect(request.url?.path == "/plans/days/\(day)/complete")
    #expect(request.httpBody == nil)
    let result = PlanDayCompletionDTO(
      id: UUID(), planDayID: day, studentID: student, source: "manual", completedAt: Date())
    return APIResponse(data: try MeetPRCodec.encoder.encode(result), statusCode: 200)
  })
  let result = try await api.completePlanDay(id: day, accessToken: "test", fill: nil)
  #expect(result.source == "manual")
}

@Test func daySkipDefaultAndLegacySnapshots() throws {
  let plan = sequencePlan()
  let next = sequencePlan()
  func cursor(_ plans: [StudentPlanView]) -> UUID? {
    StudentPlanSequence.defaultDay(
      in: plans, lastRecordedAt: [:], now: Date(), calendar: .current)?.day.id
  }
  let data = try JSONEncoder().encode(plan)
  var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
  let days = try #require(json["days"] as? [[String: Any]])
  func restored(_ status: String, all: Bool = false) throws -> StudentPlanView {
    var copy = days
    for index in copy.indices where all || index == 0 {
      copy[index]["skip"] = [
        "id": UUID().uuidString, "status": status, "reason": "rest", "requestedAt": 123,
      ]
    }
    json["days"] = copy
    return try JSONDecoder().decode(
      StudentPlanView.self, from: JSONSerialization.data(withJSONObject: json))
  }
  #expect(cursor([try JSONDecoder().decode(StudentPlanView.self, from: data)]) == plan.days[0].id)
  for status in ["pending", "declined", "future"] {
    let first = try restored(status)
    #expect(cursor([first]) == plan.days[0].id)
  }
  let approved = try restored("approved")
  #expect(cursor([approved]) == plan.days[1].id)
  let skipped = try restored("approved", all: true)
  #expect(cursor([skipped]) == nil)
  #expect(cursor([skipped, next]) == next.days[0].id)
}

@Test func daySkipWireAndCache() async throws {
  let student = UUID()
  let plan = planDTO(id: UUID(), studentID: student, publishedAt: .now, createdAt: .now)
  let day = PlanDayDTO(id: UUID(), planID: plan.id, dayOfWeek: 3, weekNumber: 1, sortOrder: 0)
  let detail = PlanWithChildrenDTO(plan: plan, days: [day])
  let encoded = try MeetPRCodec.encoder.encode(detail)
  var json = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
  var days = try #require(json["days"] as? [[String: Any]])
  json["day_skip_enabled"] = true
  for status in ["approved", "future"] {
    days[0]["skip"] = [
      "id": UUID().uuidString, "status": status, "reason": "rest",
      "requested_at": "2026-12-23T10:00:00Z", "decided_at": "2026-12-24T10:00:00Z",
    ]
    if status == "future" { days[0]["skip"] = ["status": status] }
    json["days"] = days
    let data = try JSONSerialization.data(withJSONObject: json)
    let decoded = try MeetPRCodec.decoder.decode(PlanWithChildrenDTO.self, from: data)
    let projection = StudentPlanProjection.project(detail: decoded, catalog: [])
    #expect(projection.daySkipEnabled)
    #expect(projection.days.first?.skip?.status == (status == "approved" ? .approved : nil))
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let cache = StudentPlanCache(directory: directory)
    try await cache.save(plan: projection, studentID: student)
    let saved = try #require(await cache.loadPlan(studentID: student))
    #expect(saved.daySkipEnabled)
    #expect(saved.days.first?.skip == projection.days.first?.skip)
  }
}

@Test(arguments: [200, 201])
func daySkipRequestContract(status: Int) async throws {
  let day = UUID()
  let client = UUID()
  let api = APIClient(transport: { request in
    #expect(request.url?.path.hasSuffix("/plans/days/\(day)/skip-request") == true)
    if request.httpMethod == "DELETE" { return APIResponse(data: Data(), statusCode: 204) }
    #expect(request.httpMethod == "POST")
    let body = try #require(request.httpBody)
    let json = try JSONDecoder().decode([String: String].self, from: body)
    #expect(json == ["client_id": client.uuidString, "reason": "rest"])
    let reply = """
      {"skip":{"id":"\(UUID())","status":"pending","reason":"rest",
      "requested_at":"2026-12-23T10:00:00Z","decided_at":null}}
      """
    return APIResponse(data: Data(reply.utf8), statusCode: status)
  })
  let skip = try await api.requestDaySkip(
    dayID: day, clientID: client, reason: "rest", accessToken: "test")
  #expect(skip?.status == .pending)
  try await api.removeDaySkip(dayID: day, accessToken: "test")
}

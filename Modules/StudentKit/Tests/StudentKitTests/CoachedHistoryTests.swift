import CoreModels
import Foundation
import Networking
import Testing
import ViewInspector

import struct os.OSAllocatedUnfairLock

@testable import StudentKit

extension StudentCalendarTests {
  @Test func numberedLedgerSurvivesColdCacheAndSplitsSameDay() async throws {
    try await checkLedger(sameNumber: false)
  }

  @Test func sameNumberSessionsSurviveColdCache() async throws {
    try await checkLedger(sameNumber: true)
  }

  private func checkLedger(sameNumber: Bool) async throws {
    let sessions = [UUID(), UUID()]
    func row(_ number: Int, added: Bool = false) -> String {
      let session = sameNumber ? sessions[number - 1].uuidString : nil
      let field = session.map { #""plan_session_id":"\#($0)","# } ?? ""
      return """
        {"id":"\(UUID())","student_id":"\(student)","plan_exercise_id":"\(UUID())",
        "exercise_id":"\(lift)","set_index":0,"completed":true,"weight_kg":"80","reps":5,
        "logged_date":"2026-12-07","logged_at":"2026-12-07T10:00:00Z","adhoc":\(added),
        \(field)"plan_week_number":4,"plan_day_number":\(sameNumber ? 1 : number)}
        """
    }
    let json = "{\"logs\":[\(row(2)),\(row(1)),\(row(2, added: true)),\(row(1, added: true))]}"
    let response = try MeetPRCodec.decoder.decode(AllStudentSetLogsDTO.self, from: Data(json.utf8))
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let cache = TrainingLogCache(directory: directory)
    let range = "2026-12-01"..<"2027-01-01"
    try await cache.save(
      logs: response.planned.map { $0.toDomain() }, studentID: student,
      from: range.lowerBound, endDate: range.upperBound)
    _ = await cache.saveAddedLogs(
      response.added, studentID: student, days: range,
      started: cache.beginAddedSnapshot())
    let reopened = TrainingLogCache(directory: directory)
    let rows = await reopened.loadLogs(
      studentID: student, from: range.lowerBound,
      endDate: range.upperBound)
    let extras = try await reopened.loadAddedLogs(studentID: student, days: range)
    let data = StudentCalendarData(
      days: [], logs: try #require(rows), added: extras,
      calendar: calendar)
    #expect(data.sessions[monday]?.map(\.code) == ["W4D1", sameNumber ? "W4D1" : "W4D2"])
    #expect(data.sessions[monday]?.map(\.sets.count) == [2, 2])
    #expect(data.report(for: monday, yearly: false).volume == 1600)
    let ledger = StudentWorkoutLogs(planned: try #require(rows), added: extras)
    #expect(ledger.exerciseFrequency(days: [], calendar: calendar)[lift] == 2)
  }

  @Test func legacyCacheKeepsTrainedLabelWithoutNumbers() throws {
    let added = StudentAddedSetLog(
      id: UUID(), studentID: student, exerciseID: lift,
      setIndex: 0, loggedAt: monday.addingTimeInterval(36000), weightKg: 60, reps: 4,
      completed: true)
    let old = try MeetPRCodec.decoder.decode(
      StudentSetLog.self,
      from: MeetPRCodec.encoder.encode(log(0)))
    let extra = try MeetPRCodec.decoder.decode(
      StudentAddedSetLog.self,
      from: MeetPRCodec.encoder.encode(added))
    let data = StudentCalendarData(days: [], logs: [old], added: [extra], calendar: calendar)
    #expect(data.sessions[monday]?.map(\.code) == [StudentStrings.localized(.calendarTrained)])
    #expect(data.sessions[monday]?.first?.moves.filter(\.isAdded).count == 1)
  }
}

extension StudentCalendarTests {
  @Test func calendarStartsTodayAndRoutesSessionMoveAndMultiDay() throws {
    let now = monday.addingTimeInterval(40 * 86400)
    let active = day
    let second = StudentPlanDay(id: UUID(), sortOrder: 1, date: monday, exercises: [])
    let data = StudentCalendarData(
      days: [active, second], logs: [log(0)], now: now, calendar: calendar)
    let grid = data.grid
    #expect(calendar.component(.month, from: grid.initialMonth) == 1)
    #expect(calendar.component(.month, from: grid.range.bounds.upperBound) == 2)
    #expect(grid.days[monday]?.target == .choose(monday))
    let entries = try #require(grid.days[monday]?.entries)
    guard case .label(_, .green, let moves, let target, _) = entries[0],
      case .label(_, .outline, _, _, _) = entries[1]
    else {
      Issue.record("Expected active and planned labels")
      return
    }
    #expect(target == .detail(monday, active.id, nil))
    #expect(moves.first?.target == .detail(monday, active.id, lift))
    #expect(moves.first?.segments.last?.setsAndReps == "2×5")
    #expect(grid.days[now] == nil)
  }

  @Test func movedLinksUseActualDestinationAcrossMonths() throws {
    let done = day.replacingCompletion(
      completedAt: monday, source: "student",
      actualDate: "2027-01-02")
    let data = StudentCalendarData(days: [done], logs: [], calendar: calendar)
    let actual = try #require(data.sessions.keys.first)
    let entry = try #require(data.grid.days[monday]?.entries.first)
    guard case .jump("1/2", let target, let spoken) = entry else {
      Issue.record("Expected January link")
      return
    }
    #expect(target == .detail(actual, done.id, nil))
    #expect(data.grid.days[monday]?.target == target)
    #expect(spoken.contains(StudentStrings.localized(.calendarMoved)))
  }
}

extension StudentCalendarTests {
  @Test func pickerCountsTrainingDaysExcludingWarmupsAndFills() {
    let day = day
    let id = day.exercises[0].exercise.id
    let extra = StudentAddedSetLog(
      id: UUID(), studentID: student, planDayID: UUID(),
      exerciseID: id, setIndex: 0, loggedAt: monday.addingTimeInterval(36000),
      weightKg: 60, reps: 5, completed: true)
    let records = StudentWorkoutLogs(
      planned: [log(0), log(1), log(2, warmup: true)],
      added: [extra])
    #expect(records.exerciseFrequency(days: [day], calendar: calendar)[id] == 2)
    let ignored = StudentWorkoutLogs(
      planned: [log(1, assumed: true), log(2, warmup: true)], added: [])
    #expect(ignored.exerciseFrequency(days: [day], calendar: calendar).isEmpty)
  }
}

extension StudentCalendarTests {
  @MainActor @Test func missingPlanStillShowsNumberedPersonalHistory() async throws {
    let row = StudentSetLog(
      id: UUID(), studentID: student, planExerciseID: lift, setIndex: 0, loggedAt: monday,
      planDayNumber: 2, planWeekNumber: 5, loggedDate: "2026-12-07",
      weightKg: 110, reps: 3, completed: true)
    let model = TrainingHistoryViewModel(
      plans: ThrowingStudentPlanRepository { URLError(.notConnectedToInternet) },
      logs: InMemoryStudentTrainingLogRepository(seed: [row]), now: { [monday] in monday })
    await model.load(studentID: student, includeCalendar: true)
    let data = try #require(model.calendarData)
    #expect(data.sessions.values.flatMap { $0 }.map(\.code) == ["W5D2"])
  }

  @Test func oldCoachRowsStaySeparateFromSameDayCurrentPlan() throws {
    let former = StudentSetLog(
      id: UUID(), studentID: student, planExerciseID: UUID(), setIndex: 0, loggedAt: monday,
      planDayNumber: 1, planWeekNumber: 1, loggedDate: "2026-12-07",
      weightKg: 100, reps: 5, completed: true)
    let data = StudentCalendarData(days: [day], logs: [log(1), former], calendar: calendar)
    let sessions = try #require(data.sessions[monday])
    #expect(sessions.map(\.code) == ["W1D1", "W1D1"])
    #expect(sessions.first?.day != nil)
    #expect(sessions.last?.sets.map(\.logID) == [former.id])
  }
}

extension StudentCalendarTests {
  @MainActor @Test func offlineNextDayCanReadNumbersWithoutAuthorizingWrites() async throws {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let row = StudentSetLog(
      id: UUID(), studentID: student, planExerciseID: lift, setIndex: 0,
      loggedAt: monday, planDayNumber: 3, planWeekNumber: 4,
      loggedDate: "2026-12-07", weightKg: 75, reps: 8, completed: true)
    try await TrainingLogCache(directory: directory).save(
      logs: [row], studentID: student, from: "2000-01-01", endDate: "2026-12-08")
    let repository = BackendStudentTrainingLogRepository(
      api: APIClient(transport: { _ in throw URLError(.notConnectedToInternet) }),
      session: AddedCacheSession(student: student), cache: TrainingLogCache(directory: directory))
    let range = Date(timeIntervalSince1970: 946_684_800)...monday.addingTimeInterval(86400 * 2)
    let result = try await repository.fetchHistoryLogs(studentID: student, in: range)
    #expect(result.planned.first?.planDayNumber == 3)
    #expect(result.planned.first?.planWeekNumber == 4)
    #expect(!result.isAuthoritative && !result.isCompleteLedger)
    await #expect(throws: (any Error).self) {
      _ = try await repository.fetchAllLogs(studentID: student, in: range)
    }
  }
}

extension StudentCalendarTests {
  @Test func pendingLoadsPreserveRangesDropsReferencesAndUnknowns() {
    let ref = UUID()
    let sets: [PrescribedSet] = [
      .init(id: UUID(), setIndex: 0, intensity: .weightRange(80, 85), reps: 5),
      .init(id: UUID(), setIndex: 1, weightRange: 80...85, intensity: .rpe(8), reps: 5),
      .init(id: UUID(), setIndex: 2, weightRange: 85...90, intensity: .rpe(8), reps: 5),
      .init(id: UUID(), setIndex: 3, topSetDropKg: 10, loadMode: .freeWeight, reps: 5),
      .init(id: UUID(), setIndex: 4, topSetDropKg: 5, refRowKey: ref, refSetNumber: 2, reps: 5),
      .init(
        id: UUID(), setIndex: 5, intensity: .percentage(75), refRowKey: ref,
        refSetNumber: 2, reps: 5),
      .init(id: UUID(), setIndex: 6, loadMode: .freeWeight, reps: 5),
      .init(id: UUID(), setIndex: 7, loadMode: .bodyweight, reps: 5),
      .init(id: UUID(), setIndex: 8, reps: 5),
    ]
    let move = CalendarMove(
      id: lift, exercise: nil, sets: sets.map { CalendarSet(plan: $0, log: nil) })
    let labels = move.sets.map(\.historyLoad)
    #expect(move.historyBlocks.map(\.weight) == labels)
    #expect(labels[0].contains("80–85"))
    #expect(labels[1].contains("80–85") && labels[1].contains("RPE 8"))
    #expect(labels[2].contains("85–90"))
    #expect(labels[3] == StudentFormatting.topSetDrop([10]))
    let ordinal = StudentStrings.replacing(.referenceSetNumber, values: ["2"])
    #expect(labels[4].contains(ordinal) && labels[4].contains("−5"))
    #expect(labels[5].contains(ordinal) && labels[5].contains("75%"))
    #expect(labels[6] == StudentStrings.localized(.loadTypeFreeWeight))
    #expect(labels[7] == StudentStrings.localized(.bodyweightShort))
    #expect(labels[8] == "—")
  }

  @Test func recordedSetsWithoutWeightShowBodyweightThenEffort() {
    func load(_ plan: PrescribedSet?, weight: Decimal? = nil, rpe: Decimal? = nil) -> String {
      let log = StudentSetLog(
        id: UUID(), studentID: student, planExerciseID: lift, setIndex: 0, loggedAt: monday,
        weightKg: weight, reps: 5, rpe: rpe, completed: true)
      return CalendarSet(plan: plan, log: log).historyLoad
    }
    let bodyweight = PrescribedSet(id: UUID(), setIndex: 0, loadMode: .bodyweight, reps: 5)
    let open = PrescribedSet(id: UUID(), setIndex: 0, reps: 5)
    let short = StudentStrings.localized(.bodyweightShort)
    #expect(load(bodyweight, rpe: 8) == short)
    #expect(load(bodyweight, weight: 10) == short + "+10")
    #expect(load(open, rpe: 8) == "RPE 8")
    #expect(load(nil, rpe: 8) == "RPE 8")
    #expect(load(open) == "—")
  }
}

extension StudentCalendarTests {
  @MainActor @Test func offlineHistoryUsesNewestLedgerAcrossBothStarts() async throws {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let cache = TrainingLogCache(directory: directory)
    let range = Date(timeIntervalSince1970: 946_684_800)...monday
    let end = "2026-12-08"
    let repository = BackendStudentTrainingLogRepository(
      api: APIClient(transport: { _ in throw URLError(.notConnectedToInternet) }),
      session: AddedCacheSession(student: student), cache: cache)
    try await cache.save(logs: [], studentID: student, from: "2000-01-01", endDate: end)
    let older = directory.appending(path: "student-\(student)-sets-2000-01-01-\(end).json")
    try FileManager.default.setAttributes([.modificationDate: monday], ofItemAtPath: older.path)
    let row = log(0)
    try await cache.save(logs: [row], studentID: student, from: "1970-01-01", endDate: end)
    let latest = try await repository.fetchHistoryLogs(studentID: student, in: range)
    #expect(latest.planned.map(\.id) == [row.id])
    #expect(!latest.isAuthoritative && !latest.isCompleteLedger)
    let data = StudentCalendarData(days: [day], logs: latest.planned, calendar: calendar)
    #expect(data.sessions[monday]?.first?.state == .active)
    let exact = try await repository.fetchAllLogs(studentID: student, in: range)
    #expect(exact.planned.isEmpty)
    let newer = directory.appending(path: "student-\(student)-sets-1970-01-01-\(end).json")
    try FileManager.default.setAttributes(
      [.modificationDate: monday.addingTimeInterval(-1)],
      ofItemAtPath: newer.path)
    let refreshed = try await repository.fetchHistoryLogs(studentID: student, in: range)
    #expect(refreshed.planned.isEmpty)
  }

  @MainActor @Test func offlineCatalogRestoresExerciseNamesFromDisk() async throws {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let exercise = day.exercises[0].exercise
    try await ExerciseCatalogCache(directory: directory).save(exercises: [exercise], etag: "v1")
    let plans = BackendStudentPlanRepository(
      api: APIClient(transport: { _ in throw URLError(.notConnectedToInternet) }),
      session: AddedCacheSession(student: student),
      catalogCache: ExerciseCatalogCache(directory: directory))
    #expect(try await plans.fetchExerciseCatalog().map(\.name) == [exercise.name])
  }
}

extension StudentCalendarTests {
  @MainActor @Test func reopeningOfflineAfterNewYearResetsMonthAndListDay() async throws {
    let time = OSAllocatedUnfairLock(initialState: monday.addingTimeInterval(43200))
    let model = TrainingHistoryViewModel(
      plans: ThrowingStudentPlanRepository { URLError(.notConnectedToInternet) },
      logs: InMemoryStudentTrainingLogRepository(seed: [log(0)]),
      now: { time.withLock { $0 } })
    await model.load(studentID: student, includeCalendar: true)
    let old = try #require(model.calendarData?.grid)
    #expect(calendar.component(.month, from: old.initialMonth) == 12)
    let january = monday.addingTimeInterval(40 * 86400 + 43200)
    time.withLock { $0 = january }
    await model.load(studentID: student, includeCalendar: true)
    let current = try #require(model.calendarData?.grid)
    #expect(current.initialMonth == current.range.month(of: january))
    #expect(
      current.selection(in: current.initialMonth) == WorkoutDatePolicy.gymDayToday(now: january))
    #expect(current.days == old.days)
  }
}

extension StudentCalendarTests {
  @MainActor @Test func listSpeaksMissedRepetitionsWithoutHints() throws {
    let plan = PrescribedSet(id: UUID(), setIndex: 0, weightKg: 100, reps: 5)
    let short = StudentSetLog(
      id: UUID(), studentID: student, planExerciseID: lift, setIndex: 0,
      loggedAt: monday, weightKg: 100, reps: 3, completed: true)
    let chip = CalendarSetChip(name: "Squat", row: CalendarSet(plan: plan, log: short))
    let text = try chip.inspect().find(text: "× 3/5")
    let spoken = try text.accessibilityLabel().string()
    #expect(spoken.contains("3/5"))
    #expect(spoken.contains(StudentStrings.localized(.calendarMissed)))
  }
}

extension StudentCalendarTests {
  @Test func differentReferenceRowsDoNotCollapseAtTheSamePercentage() {
    let sets = [100, 120].enumerated().map { index, weight in
      PrescribedSet(
        id: UUID(), setIndex: index, intensity: .percentage(80), refRowKey: UUID(),
        refSetNumber: 1, refActualKg: Decimal(weight), reps: 5)
    }
    let move = CalendarMove(
      id: lift, exercise: nil, sets: sets.map { CalendarSet(plan: $0, log: nil) })
    #expect(move.historyBlocks.count == 2)
    #expect(move.sets[0].historyLoad != move.sets[1].historyLoad)
  }
}

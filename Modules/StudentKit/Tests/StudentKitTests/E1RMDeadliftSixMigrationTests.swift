import CoreModels
import Foundation
import RepositoryContracts
import Testing

@testable import StudentKit

@MainActor
struct E1RMDeadliftSixMigrationTests {
  private let studentID = UUID()
  private let exerciseID = UUID()
  private let slotID = UUID()
  private let date = Date(timeIntervalSince1970: 1_780_000_000)
  private let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  private var marker: UserDefaultsE1RMMigrationStore {
    UserDefaultsE1RMMigrationStore(version: "e1rm-deadlift-six-v1")
  }

  private func prepareUpgrade() async {
    await UserDefaultsE1RMMigrationStore().markCompleted(studentID: studentID)
    await UserDefaultsE1RMMigrationStore(version: "e1rm-extended-rpe-table-v1")
      .markCompleted(studentID: studentID)
  }

  private func cleanUp() {
    try? FileManager.default.removeItem(at: directory)
    for version in [
      "coach-rpe-low-rpe-replay-v2", "e1rm-extended-rpe-table-v1", "e1rm-deadlift-six-v1",
    ] {
      UserDefaults.standard.removeObject(
        forKey: "e1rm-migration.\(version).\(studentID.uuidString.lowercased())")
    }
  }

  private func gate(
    _ logs: any StudentTrainingLogRepository, _ repository: LocalE1RMRepository
  ) -> E1RMCompetitionLiftGateViewModel {
    let exercise = Exercise(
      id: exerciseID, name: "传统硬拉", exerciseType: .mainLift, mainLiftFamily: .deadlift,
      isCompetitionLift: true, competitionStance: .conventional,
      muscleGroups: [], equipment: [], createdAt: date)
    let slot = StudentPlanExercise(
      id: slotID, exercise: exercise, sequenceIndex: 0, prescribedSets: [])
    let plan = StudentPlanView(
      cycleID: UUID(), weekIndex: 1, startDate: date,
      days: [StudentPlanDay(id: UUID(), date: date, exercises: [slot])])
    return E1RMCompetitionLiftGateViewModel(
      plans: CoachRPEPlanRepository(plan: plan), logs: logs,
      onboarding: InMemoryOnboardingRepository(studentId: studentID), e1rm: repository)
  }

  private func log(
    reps: Int = 6, weight: Decimal = 150, offset: TimeInterval = 60
  ) -> StudentSetLog {
    StudentSetLog(
      id: UUID(), studentID: studentID, planExerciseID: slotID, setIndex: 0,
      loggedAt: date.addingTimeInterval(offset), weightKg: weight, reps: reps,
      rpe: 6, coachRPE: 8, completed: true)
  }

  @Test func upgradeAddsOnlyMissingSixRepPointsAndKeepsMeasuredRecords() async throws {
    defer { cleanUp() }
    await prepareUpgrade()
    let repository = LocalE1RMRepository(directory: directory)
    let five = E1RMHistoryPoint(
      id: UUID(), studentId: studentID, exerciseId: exerciseID, family: .deadlift,
      setLogId: UUID(), computedAt: date, e1RMKg: 180, sourceWeightKg: 145,
      sourceReps: 5, sourceRPE: 8)
    let six = log()
    let baseline = E1RMWeightBaseline(
      studentId: studentID, family: .deadlift, maxWeightKg: 145, setLogId: five.setLogId,
      achievedAt: date, previousMaxWeightKg: 140)
    let event = PRBreakthroughEvent(
      id: UUID(), studentId: studentID, exerciseId: exerciseID, family: .deadlift,
      setLogId: five.setLogId, pointId: five.id, breakthroughE1RMKg: 180,
      previousMaxE1RMKg: 175, breakthroughWeightKg: 145, previousMaxWeightKg: 140,
      occurredAt: date, acknowledgedAt: date)
    try await repository.replaceHistory(
      studentId: studentID, with: [five], weightBaselines: [baseline], prEvents: [event])
    let logs = InMemoryStudentTrainingLogRepository(seed: [log(reps: 5), six, log(reps: 7)])

    let first = gate(logs, repository)
    await first.migrate(studentID: studentID)
    #expect(first.state == .ready)
    #expect(await marker.isCompleted(studentID: studentID))
    let reloaded = LocalE1RMRepository(directory: directory)
    let history = try await reloaded.fetchHistory(studentId: studentID, family: .deadlift)
    #expect(history.map(\.setLogId) == [five.setLogId, six.id])
    #expect(history.first == five)
    #expect(try await reloaded.fetchWeightBaselines(studentId: studentID) == [baseline])
    #expect(try await reloaded.prEvents(studentId: studentID, since: .distantPast) == [event])
    let added = try #require(history.first { $0.setLogId == six.id })
    #expect(added.computedAt == six.loggedAt)
    #expect(added.sourceReps == 6 && added.sourceRPE == 6 && added.sourceCoachRPE == 8)
    #expect(added.confidence == .normal && added.origin == .logged)
    #expect(abs(added.e1RMKg - 190.8396946565) < 0.0001)

    try await logs.recordSet(log(offset: 120))
    await gate(logs, reloaded).migrate(studentID: studentID)
    #expect(try await reloaded.fetchHistory(studentId: studentID, family: .deadlift) == history)
  }

  @Test(arguments: [true, false])
  func offlineLaunchIsReadyAndRetriesOnNextLaunch(cached: Bool) async throws {
    defer { cleanUp() }
    await prepareUpgrade()
    let repository = LocalE1RMRepository(directory: directory)
    let six = log()
    let offline = SettledDayLogs()
    offline.authoritative = false
    offline.base = InMemoryStudentTrainingLogRepository(seed: [six])
    let failure = MigrationLogReader()
    let first = cached ? gate(offline, repository) : gate(failure, repository)
    failure.read = {
      #expect(first.state == .ready)
      throw URLError(.notConnectedToInternet)
    }
    await first.migrate(studentID: studentID)
    failure.read = nil
    #expect(first.state == .ready)
    #expect(!(await marker.isCompleted(studentID: studentID)))
    #expect(try await repository.fetchHistory(studentId: studentID, family: .deadlift).isEmpty)

    let online = gate(offline.base, repository)
    await online.migrate(studentID: studentID)
    #expect(online.state == .ready)
    #expect(await marker.isCompleted(studentID: studentID))
    let history = try await repository.fetchHistory(studentId: studentID, family: .deadlift)
    #expect(history.map(\.setLogId) == [six.id])
  }

  @Test func liveWriteDuringFetchWinsAndLeavesBackfillRetryable() async throws {
    defer { cleanUp() }
    await prepareUpgrade()
    let repository = LocalE1RMRepository(directory: directory)
    let six = log()
    let live = E1RMHistoryPoint(
      id: UUID(), studentId: studentID, exerciseId: exerciseID, family: .deadlift,
      setLogId: UUID(), computedAt: date.addingTimeInterval(90), e1RMKg: 210,
      sourceWeightKg: 170, sourceReps: 5, sourceRPE: 8)
    let reader = MigrationLogReader()
    reader.read = {
      try await repository.recordPoint(live)
      return [six]
    }
    await gate(reader, repository).migrate(studentID: studentID)
    #expect(try await repository.fetchHistory(studentId: studentID, family: .deadlift) == [live])
    #expect(!(await marker.isCompleted(studentID: studentID)))

    reader.read = { [six] }
    await gate(reader, repository).migrate(studentID: studentID)
    let points = try await repository.fetchHistory(studentId: studentID, family: .deadlift)
    #expect(points.map(\.setLogId) == [six.id, live.setLogId])
    #expect(points.last == live)
    #expect(await marker.isCompleted(studentID: studentID))
  }

  @Test func plannedAndAddedDeadliftsShareOnlyEarlierTrustedPoints() async throws {
    defer { cleanUp() }
    await prepareUpgrade()
    let repository = LocalE1RMRepository(directory: directory)
    let existing = log(offset: 300)
    let later = E1RMHistoryPoint(
      id: UUID(), studentId: studentID, exerciseId: exerciseID, family: .deadlift,
      setLogId: existing.id, computedAt: existing.loggedAt, e1RMKg: 300,
      sourceWeightKg: 235, sourceReps: 6, sourceRPE: 8)
    try await repository.recordPoint(later)
    let added = StudentAddedSetLog(
      id: UUID(), studentID: studentID, planDayID: UUID(), exerciseID: exerciseID,
      setIndex: 0, loggedAt: date, weightKg: 150, reps: 6, rpe: 6, coachRPE: 8, completed: true)
    let spike = log(weight: 205)
    let stillHigh = log(weight: 190, offset: 120)
    let normal = log(weight: 160, offset: 180)
    let logs = InMemoryStudentTrainingLogRepository(
      seed: [existing, normal, stillHigh, spike, spike], added: [added])

    await gate(logs, repository).migrate(studentID: studentID)

    let points = try await repository.fetchHistory(studentId: studentID, family: .deadlift)
    #expect(points.map(\.setLogId) == [added.id, spike.id, stillHigh.id, normal.id, existing.id])
    #expect(points.map(\.confidence) == [.normal, .low, .low, .normal, .normal])
    #expect(points.last == later)
    #expect(try await repository.fetchWeightBaselines(studentId: studentID).isEmpty)
    #expect(try await repository.prEvents(studentId: studentID, since: .distantPast).isEmpty)
  }
}

@MainActor
private final class MigrationLogReader: StudentTrainingLogRepository {
  var read: (() async throws -> [StudentSetLog])?

  func fetchLogs(studentID: UUID, in dateRange: ClosedRange<Date>) async throws -> [StudentSetLog] {
    try await read?() ?? []
  }

  func recordSet(_ log: StudentSetLog) async throws -> StudentSetLog { throw TestError() }

  func fetchLogsForExercise(studentID: UUID, planExerciseID: UUID) async throws -> [StudentSetLog] {
    throw TestError()
  }
}

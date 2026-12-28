import CoreModels
import Foundation
import RepositoryContracts
import Testing

@testable import StudentKit

@MainActor
struct AllDayWeightRangeOfflineTests {
  private let student = StudentDemoSeed.studentID
  private let now = Date(timeIntervalSince1970: 1_800_000_000)
  private let dayA = UUID()
  private let dayB = UUID()
  private let slotA = UUID()
  private let setA = UUID()
  private let exerciseID = UUID()
  private let server = UUID()
  private let history = InMemoryE1RMRepository()

  private func point(_ id: UUID, family: LiftFamily = .bench, weight: Double = 115)
    -> E1RMHistoryPoint
  {
    E1RMHistoryPoint(
      id: UUID(), studentId: student, exerciseId: exerciseID, family: family, setLogId: id,
      computedAt: now.addingTimeInterval(-60), e1RMKg: weight / 0.863,
      sourceWeightKg: weight, sourceReps: 3, sourceRPE: 8)
  }

  private func synced(
    _ id: UUID, reps: Int = 3, effort: Decimal? = 8, coach: Decimal? = nil,
    weight: Decimal = 115, index: Int = 0
  ) -> StudentSetLog {
    StudentSetLog(
      id: id, studentID: student, planExerciseID: slotA, exerciseID: exerciseID, setIndex: index,
      loggedAt: now.addingTimeInterval(-60), weightKg: weight, reps: reps, rpe: effort,
      coachRPE: coach, completed: true)
  }

  private func offline(
    family: LiftFamily = .bench, warmup: Bool = false, logs: [StudentSetLog] = [],
    added: [StudentAddedSetLog] = [], catalogOffline: Bool = false,
    profile: (any OnboardingProfileReading)? = nil
  ) async throws -> TodayWorkoutViewModel {
    let lift = Exercise(
      id: exerciseID, name: "Lift", exerciseType: .mainLift, mainLiftFamily: family,
      isCompetitionLift: true, muscleGroups: [], equipment: [], createdAt: now)
    func day(_ id: UUID, slot: UUID, set: UUID, date: Date) -> StudentPlanDay {
      let target = PrescribedSet(
        id: set, setIndex: 0, setType: warmup && id == dayA ? .warmup : .working,
        reps: 3, rpe: 8)
      // Keep one set open so the offline completion gate never blocks a day switch.
      let remaining = PrescribedSet(id: UUID(), setIndex: 1, reps: 3, rpe: 8)
      let exercise = StudentPlanExercise(
        id: slot, exercise: lift, sequenceIndex: 0, prescribedSets: [target, remaining])
      return StudentPlanDay(id: id, date: date, exercises: [exercise])
    }
    let prior = now.addingTimeInterval(-86_400)
    let plan = StudentPlanView(
      cycleID: UUID(), weekIndex: 1, startDate: prior,
      days: [
        day(dayA, slot: slotA, set: setA, date: prior),
        day(dayB, slot: UUID(), set: UUID(), date: now),
      ])
    let queue = try SetSyncQueue(
      studentID: student, storage: MemorySetSyncStorage(), now: { [now] in now },
      send: { _ in throw URLError(.notConnectedToInternet) })
    let plans: any StudentPlanRepository =
      catalogOffline
      ? CatalogOfflinePlans(plan: plan)
      : InMemoryStudentPlanRepository(
        store: TestStudentPlanStore(seed: [student: plan]), now: { [now] in now })
    let model = TodayWorkoutViewModel(
      plans: plans, logs: InMemoryStudentTrainingLogRepository(seed: logs, added: added),
      e1rm: history, setSyncQueue: queue, onboarding: profile, now: { [now] in now })
    await model.load(dayID: dayA, studentID: student)
    return model
  }

  private func hint(_ model: TodayWorkoutViewModel, on id: UUID) async throws -> String? {
    await model.load(dayID: id, studentID: student)
    #expect(model.currentDay?.id == id)
    let row = try #require(model.currentDrafts?.first)
    return model.allDayWeightHint(for: row)?.weight
  }

  @Test(arguments: [false, true])
  func pendingEditSupersedesBothServerAndLocalPoints(hasLocalPoint: Bool) async throws {
    try await history.recordPoint(point(server))
    if hasLocalPoint { try await history.recordPoint(point(setA, weight: 125)) }
    let model = try await offline(logs: [synced(server)])
    model.updateWeight(rowIndex: 0, weight: 100)
    try #require(await model.saveAllDayRow(rowIndex: 0))
    #expect(try await hint(model, on: dayB) == "97.5–102.5 kg")
    let stored = try await history.fetchHistory(studentId: student, family: .bench)
    #expect(Set(stored.map(\.sourceWeightKg)) == (hasLocalPoint ? [115, 125] : [115]))
  }

  @Test func sixRepDeadliftRecalculatesTheRangeFromTheOldTriple() async throws {
    try await history.recordPoint(point(server, family: .deadlift))
    let model = try await offline(family: .deadlift, logs: [synced(server)])
    model.updateReps(rowIndex: 0, reps: 6)
    try #require(await model.saveAllDayRow(rowIndex: 0))
    #expect(try await hint(model, on: dayB) == "122.5–130 kg")
  }

  @Test func sevenRepDeadliftInvalidatesTheOldTriple() async throws {
    try await history.recordPoint(point(server, family: .deadlift))
    let model = try await offline(family: .deadlift, logs: [synced(server)])
    model.updateReps(rowIndex: 0, reps: 7)
    try #require(await model.saveAllDayRow(rowIndex: 0))
    #expect(try await hint(model, on: dayB) == nil)
  }

  @Test func deletedExtraDoesNotReturnAsHistoryOnEitherDay() async throws {
    let model = try await offline()
    model.addExtraSet(exerciseID: slotA)
    let extra = try #require(model.currentDrafts?.last)
    try #require(extra.isExtra)
    model.updateWeight(rowIndex: 2, weight: 115)
    model.updateEffort(rowIndex: 2, rpe: 8, rir: nil)
    try #require(await model.saveAllDayRow(rowIndex: 2, completed: true))
    try await history.recordPoint(point(extra.id))
    try #require(await model.removeStudentRow(id: extra.id))
    #expect(try await hint(model, on: dayB) == nil)
    #expect(try await hint(model, on: dayA) == nil)
  }

  @Test func pendingPrescribedWarmupNeverEntersHistory() async throws {
    let model = try await offline(warmup: true)
    model.updateWeight(rowIndex: 0, weight: 115)
    try #require(await model.saveAllDayRow(rowIndex: 0, completed: true))
    try await history.recordPoint(point(setA))
    #expect(try await hint(model, on: dayB) == nil)
  }

  @Test func justCompletedSetIsAvailableBeforeTheFirstReceipt() async throws {
    let model = try await offline()
    model.updateWeight(rowIndex: 0, weight: 100)
    try #require(await model.saveAllDayRow(rowIndex: 0, completed: true))
    #expect(try await hint(model, on: dayB) == "97.5–102.5 kg")
    #expect(try await history.fetchHistory(studentId: student, family: .bench).isEmpty)
  }
}

extension AllDayWeightRangeOfflineTests {
  @Test func newerServerRowWinsRegardlessOfIDAndLedgerOrder() async throws {
    let older = StudentSetLog(
      id: server, studentID: student, planExerciseID: slotA, exerciseID: exerciseID,
      setIndex: 0, loggedAt: now.addingTimeInterval(-180), weightKg: 115, reps: 3, rpe: 8,
      completed: true)
    try await history.recordPoint(point(server))
    let replacement = synced(UUID(), weight: 100)
    let model = try await offline(logs: [replacement, older])
    #expect(try await hint(model, on: dayB) == "97.5–102.5 kg")
  }

  @Test func syncedSevenRepsOrIneligibleRPEInvalidateTheStoredDeadliftEstimate() async throws {
    try await history.recordPoint(point(server, family: .deadlift))
    for log in [synced(server, reps: 7), synced(server, effort: 6), synced(server, effort: nil)] {
      let model = try await offline(family: .deadlift, logs: [log])
      #expect(try await hint(model, on: dayB) == nil)
    }
  }

  @Test func pendingEditKeepsCalibrationAndLaterUndoInvalidatesTheSet() async throws {
    try await history.recordPoint(point(server))
    let model = try await offline(logs: [synced(server, coach: 9)])
    model.updateWeight(rowIndex: 0, weight: 100)
    try #require(await model.saveAllDayRow(rowIndex: 0))
    #expect(try await hint(model, on: dayB) == "95–100 kg")
    await model.load(dayID: dayA, studentID: student)
    await model.cycleSetResult(id: setA)
    await model.cycleSetResult(id: setA)
    #expect(try await hint(model, on: dayB) == nil)
  }

  @Test func addedSetEditAndRemovalCoverBothIDs() async throws {
    let added = StudentAddedSetLog(
      id: server, studentID: student, planDayID: dayA, exerciseID: exerciseID, setIndex: 0,
      loggedAt: now.addingTimeInterval(-60), weightKg: 115, reps: 3, rpe: 8, completed: true)
    try await history.recordPoint(point(server))
    let model = try await offline(added: [added])
    let local = try #require(model.currentDrafts?.last)
    try #require(local.isStudentAdded)
    try await history.recordPoint(point(local.id))
    model.updateWeight(rowIndex: 2, weight: 100)
    try #require(await model.saveAllDayRow(rowIndex: 2, completed: true))
    #expect(try await hint(model, on: dayB) == "97.5–102.5 kg")
    await model.load(dayID: dayA, studentID: student)
    let restored = try #require(model.currentDrafts?.last)
    try #require(await model.removeStudentRow(id: restored.id))
    #expect(try await hint(model, on: dayB) == nil)
  }
}

extension AllDayWeightRangeOfflineTests {
  @Test func prescriptionAloneDoesNotEraseAnUnmatchedOfflinePoint() async throws {
    try await history.recordPoint(point(setA))
    let model = try await offline()
    #expect(try await hint(model, on: dayB) == "112.5–117.5 kg")
    #expect(try await hint(model, on: dayA) == nil)
  }

  @Test func unacknowledgedJumpStillNeedsNormalConfidence() async throws {
    try await history.recordPoint(point(UUID(), weight: 100))
    let model = try await offline()
    model.updateWeight(rowIndex: 0, weight: 180)
    try #require(await model.saveAllDayRow(rowIndex: 0, completed: true))
    #expect(try await hint(model, on: dayB) == "97.5–102.5 kg")
  }
}

extension AllDayWeightRangeOfflineTests {
  @Test func offlineTypoOnAStoredSetIsJudgedAgainLikeANewOne() async throws {
    try await history.recordPoint(point(server, weight: 100))
    try await history.recordPoint(point(UUID(), weight: 100))
    let model = try await offline(logs: [synced(server, weight: 100)])
    model.updateWeight(rowIndex: 0, weight: 180)
    try #require(await model.saveAllDayRow(rowIndex: 0))
    #expect(try await hint(model, on: dayB) == "97.5–102.5 kg")
  }

  @Test func aCoachCalibrationIsJudgedAgainstTheValueItReplaces() async throws {
    let lighter = UUID()
    try await history.recordPoint(point(server, weight: 100))
    try await history.recordPoint(
      E1RMHistoryPoint(
        id: UUID(), studentId: student, exerciseId: exerciseID, family: .bench, setLogId: lighter,
        computedAt: now.addingTimeInterval(-60), e1RMKg: 85 / 0.837, sourceWeightKg: 85,
        sourceReps: 3, sourceRPE: 7))
    let model = try await offline(logs: [
      synced(server, coach: 7, weight: 100), synced(lighter, effort: 7, weight: 85, index: 1),
    ])
    #expect(try await hint(model, on: dayB) == "100–105 kg")
  }

  @Test func correctingASyncedTypoClearsItsLowConfidence() async throws {
    try await history.recordPoint(
      E1RMHistoryPoint(
        id: UUID(), studentId: student, exerciseId: exerciseID, family: .bench, setLogId: server,
        computedAt: now.addingTimeInterval(-60), e1RMKg: 180 / 0.863, sourceWeightKg: 180,
        sourceReps: 3, sourceRPE: 8, confidence: .low))
    let model = try await offline(logs: [synced(server, weight: 180)])
    #expect(try await hint(model, on: dayB) == nil)
    await model.load(dayID: dayA, studentID: student)
    model.updateWeight(rowIndex: 0, weight: 80)
    try #require(await model.saveAllDayRow(rowIndex: 0))
    #expect(try await hint(model, on: dayB) == "77.5–82.5 kg")
  }

  @Test func lightSetsStillGuardAgainstAnOfflineJump() async throws {
    try await history.recordPoint(point(server, weight: 100))
    let model = try await offline(logs: [synced(server, effort: 6, weight: 100)])
    model.updateWeight(rowIndex: 1, weight: 180)
    try #require(await model.saveAllDayRow(rowIndex: 1, completed: true))
    #expect(try await hint(model, on: dayB) == nil)
  }

  @Test func shortOfflineCatalogKeepsImportsButNotUnknownLoggedLifts() async throws {
    func stranger(_ origin: E1RMPointOrigin, _ weight: Double) -> E1RMHistoryPoint {
      E1RMHistoryPoint(
        id: UUID(), studentId: student, exerciseId: UUID(), family: .bench, setLogId: UUID(),
        computedAt: now.addingTimeInterval(-60), e1RMKg: weight / 0.863, sourceWeightKg: weight,
        sourceReps: 3, sourceRPE: 8, origin: origin)
    }
    try await history.recordPoint(stranger(.logged, 130))
    let model = try await offline(catalogOffline: true)
    #expect(try await hint(model, on: dayB) == nil)
    try await history.recordPoint(stranger(.imported, 100))
    #expect(try await hint(model, on: dayA) == "97.5–102.5 kg")
  }

  @Test func losingTheNetworkKeepsTheUnitAndRegisteredMax() async throws {
    let profile = OnlineOnceProfile(
      profile: OnboardingProfile(
        userId: student, unitPreference: .lb, bench1RMKg: 133.3,
        createdAt: .distantPast, updatedAt: .distantPast))
    let model = try await offline(profile: profile)
    #expect(try await hint(model, on: dayB) == "245–260 lb")
    #expect(try await hint(model, on: dayA) == "245–260 lb")
  }

  @Test func rowsThatNeverHadAHintKeepTheirEditorOpen() async throws {
    let model = try await offline()
    let row = try #require(model.currentDrafts?.first)
    #expect(model.allDayWeightRange(for: row, ignoringResult: true) == nil)
    model.updateWeight(rowIndex: 0, weight: 115)
    try #require(await model.saveAllDayRow(rowIndex: 0, completed: true))
    let done = try #require(model.currentDrafts?.first)
    #expect(model.allDayWeightRange(for: done) == nil)
    #expect(model.allDayWeightRange(for: done, ignoringResult: true) != nil)
  }
}

private struct CatalogOfflinePlans: StudentPlanRepository, ExerciseCatalogReading {
  let plan: StudentPlanView
  func fetchCurrentPlan(studentID: UUID) async throws -> StudentPlanView? { plan }
  func fetchDay(studentID: UUID, date: Date) async throws -> StudentPlanDay? { plan.days.first }
  func fetchCycleDays(studentID: UUID) async throws -> [StudentPlanDay] { plan.days }
  func fetchExerciseCatalog() async throws -> [Exercise] {
    throw URLError(.notConnectedToInternet)
  }
}

private actor OnlineOnceProfile: OnboardingProfileReading {
  private var profile: OnboardingProfile?
  init(profile: OnboardingProfile) { self.profile = profile }
  func fetchProfile(studentId: UUID) async throws -> OnboardingProfile? {
    guard let current = profile else { throw URLError(.notConnectedToInternet) }
    profile = nil
    return current
  }
}

import CoreModels
import Foundation
import Testing

@testable import StudentKit

struct RPEWeightRangeTests {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)
  private typealias Row = TodayWorkoutSetRowDraft

  private func row(
    _ set: PrescribedSet = .init(id: UUID(), setIndex: 0, reps: 3, rpe: 8),
    family: LiftFamily? = .bench, order: Int = 0, catalog: Bool = true
  ) -> Row {
    Row(
      id: set.id, planExerciseID: UUID(), exerciseID: UUID(), exerciseName: "Bench",
      isCatalogExercise: catalog, isAccessory: false, isMainLift: true, liftFamily: family,
      planExerciseSortOrder: order, prescribed: set)
  }

  private func point(
    _ value: Double, days: Int = 1, family: LiftFamily = .bench, logID: UUID = UUID(),
    weight: Double = 115, reps: Int = 3, rpe: Double? = 8, coach: Double? = nil
  ) -> E1RMHistoryPoint {
    E1RMHistoryPoint(
      id: UUID(), studentId: UUID(), exerciseId: UUID(), family: family, setLogId: logID,
      computedAt: now.addingTimeInterval(-Double(days) * 86_400), e1RMKg: value,
      sourceWeightKg: weight, sourceReps: reps, sourceRPE: rpe, sourceCoachRPE: coach)
  }

  private func completed(_ effort: Decimal, index: Int = 0, order: Int = 0) -> Row {
    var draft = row(.init(id: UUID(), setIndex: index), order: order)
    draft.completed = true
    draft.actualReps = 3
    draft.actualWeight = 115
    draft.actualRPE = effort
    draft.loggedSetID = UUID()
    return draft
  }

  @Test func specExamples() {
    func range(
      _ base: Double, _ intensity: PrescribedIntensity = .rpe(8), reps: Int = 3,
      maxReps: Int? = nil, unit: UnitPreference = .kg, today: [Row] = []
    ) -> ClosedRange<Double>? {
      let set = PrescribedSet(
        id: UUID(), setIndex: 0, intensity: intensity, reps: reps, repsMax: maxReps)
      return RPEWeightRange.suggest(
        for: row(set), today: today, history: [point(base)], unit: unit, now: now)
    }
    let failure = row(.init(id: UUID(), setIndex: 0, setType: .failed, reps: 1, rpe: 9))
    #expect(
      RPEWeightRange.suggest(for: failure, today: [], history: [point(100)], unit: .kg, now: now)
        == nil)
    #expect(range(133.3) == 112.5...117.5)
    #expect(range(133.3, .rpeRange(7, 8)) == 110...117.5)
    #expect(range(133.3, today: [completed(9)]) == 107.5...115)
    #expect(range(46.4) == 37.5...40)
    #expect(range(212, .rpeRange(7, 8)) == 172.5...187.5)
    #expect(range(264.6, .rpe(6)) == 210...220)
    #expect(range(133.3, maxReps: 5) == 105...117.5)
    #expect(range(133.3, .rpe(10), reps: 1) == 130...137.5)
    #expect(range(133.3, unit: .lb) == 245...260)
    #expect(range(46.4, unit: .lb) == 85...90)
  }

  @Test func onlyCompetitionPrescriptionsWithoutLoad() {
    func range(_ draft: Row) -> ClosedRange<Double>? {
      RPEWeightRange.suggest(for: draft, today: [], history: [point(133.3)], unit: .kg, now: now)
    }
    let invalid: [PrescribedSet] = [
      .init(id: UUID(), setIndex: 0, weightKg: 100, reps: 3, rpe: 8),
      .init(id: UUID(), setIndex: 0, weightRange: 90...100, reps: 3, rpe: 8),
      .init(id: UUID(), setIndex: 0, loadMode: .bodyweight, reps: 3, rpe: 8),
      .init(id: UUID(), setIndex: 0, loadMode: .freeWeight, reps: 3, rpe: 8),
      .init(id: UUID(), setIndex: 0, topSetDropKg: 10, reps: 3, rpe: 8),
      .init(id: UUID(), setIndex: 0, refRowKey: UUID(), refSetNumber: 1, reps: 3, rpe: 8),
      .init(id: UUID(), setIndex: 0, intensity: .percentage(80), reps: 3),
      .init(id: UUID(), setIndex: 0, intensity: .rir(2), reps: 3),
      .init(id: UUID(), setIndex: 0, intensity: .rpeRange(5, 7), reps: 3),
      .init(id: UUID(), setIndex: 0, intensity: .rpeRange(7, 11), reps: 3),
      .init(id: UUID(), setIndex: 0, intensity: .rpeRange(9, 8), reps: 3),
      .init(id: UUID(), setIndex: 0, setType: .warmup, reps: 3, rpe: 8),
      .init(id: UUID(), setIndex: 0, setType: .failed, reps: 1, rpe: 9),
      .init(id: UUID(), setIndex: 0, setType: .amrap, reps: 3, rpe: 8),
      .init(id: UUID(), setIndex: 0, rpe: 8),
      .init(id: UUID(), setIndex: 0, reps: 0, rpe: 8),
      .init(id: UUID(), setIndex: 0, reps: 3, repsMax: 13, rpe: 8),
      .init(id: UUID(), setIndex: 0, reps: 4, repsMax: 3, rpe: 8),
    ]
    for set in invalid { #expect(range(row(set)) == nil) }
    #expect(range(row(family: nil)) == nil)
    #expect(range(row(catalog: false)) == nil)
    var added = row()
    added.isExtra = true
    #expect(range(added) == nil)
    added.isExtra = false
    added.studentAddedDayID = UUID()
    #expect(range(added) == nil)
    var warmup = row()
    warmup.isWarmup = true
    #expect(range(warmup) == nil)
    #expect(range(row(.init(id: UUID(), setIndex: 0, reps: 12, rpe: 6))) != nil)
  }

  private func range(
    _ rows: [Row], _ points: [E1RMHistoryPoint] = [], registered: Decimal? = nil,
    family: LiftFamily = .bench, coach: [UUID: Decimal] = [:]
  ) -> ClosedRange<Double>? {
    RPEWeightRange.suggest(
      for: row(family: family), today: rows, history: points, unit: .kg, now: now,
      registeredOneRMKg: registered, coachRPE: coach)
  }

  @Test func lastEligibleTodayOverridesHistory() throws {
    let first = completed(8)
    let last = completed(9, index: 1)
    let logID = try #require(last.loggedSetID)
    #expect(range([last, first], [point(200)]) == 107.5...115)
    #expect(range([completed(9, order: 1), completed(8, index: 3)]) == 107.5...115)
    #expect(range([last], coach: [logID: 8]) == 112.5...117.5)
    #expect(range([last], coach: [logID: 6]) == nil)
    var failed = last
    failed.failed = true
    #expect(range([first, failed]) == 112.5...117.5)
    let history = [point(200, logID: logID), point(133.3, days: 28), point(100)]
    #expect(range([failed], history, registered: 180) == 112.5...117.5)
    failed.completed = false
    failed.failed = false
    #expect(range([failed], history) == 112.5...117.5)
    var warmup = last
    warmup.isWarmup = true
    var filled = last
    filled.filledBy = "hold"
    var assumed = last
    assumed.assumed = true
    var highReps = last
    highReps.actualReps = 11
    var missing = last
    missing.actualRPE = nil
    var empty = last
    empty.actualWeight = 0
    for invalid in [warmup, filled, assumed, highReps, missing, empty, completed(6), completed(11)]
    {
      #expect(range([invalid]) == nil)
    }
    #expect(range([first], family: .squat) == nil)
  }

  @Test func recentBestFallsBackToRegistration() {
    let stale = [
      point(200, days: 29), point(200, days: -1), point(200, family: .squat),
      point(200, weight: 0), point(200, reps: 0), point(200, reps: 11),
      point(200, rpe: nil), point(200, rpe: 6), point(200, coach: 6), point(200, rpe: 11),
      point(200).replacing(confidence: .low),
    ]
    #expect(range([], stale) == nil)
    #expect(range([], stale, registered: 133.3) == 112.5...117.5)
    #expect(range([], [point(133.3, rpe: 6, coach: 7)]) == 112.5...117.5)
    #expect(range([], [point(133.3, family: .deadlift, reps: 7)], family: .deadlift) == nil)
    #expect(
      range([], [point(133.3, family: .deadlift, reps: 6)], family: .deadlift) == 112.5...117.5)
    #expect(
      range([], [point(133.3, family: .deadlift, reps: 5)], family: .deadlift) == 112.5...117.5)
    #expect(range([], registered: 2) == nil)
  }
}

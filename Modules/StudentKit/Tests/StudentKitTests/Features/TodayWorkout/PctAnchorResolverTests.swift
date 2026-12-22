import CoreModels
import Foundation
import Testing

@testable import StudentKit

@Suite struct PctAnchorResolverTests {
  private let exerciseID = UUID()

  @Test func topSetAfterBackoffIsNotAPrecedingCandidate() {
    let result = resolveTopSet(
      targetSortOrder: 1,
      sets: [logged(sortOrder: 2, weight: 200)]
    )

    #expect(result == unresolved(.topSetNotCompleted))
  }

  @Test func topSetUsesMaximumEligibleActualWeightOnly() {
    let otherExerciseID = UUID()
    let result = resolveTopSet(
      targetSortOrder: 10,
      sets: [
        logged(sortOrder: 1, weight: 180),
        logged(sortOrder: 2, weight: 190, failed: true),
        logged(sortOrder: 3, weight: 195, completed: false),
        logged(sortOrder: 4, weight: 0),
        logged(sortOrder: 5, weight: 205, reps: 0),
        logged(sortOrder: 6, weight: 200),
        logged(sortOrder: 7, weight: 220, exerciseID: otherExerciseID),
      ]
    )

    #expect(result.resolvedKg == 170)
    #expect(result.source == .topSet(anchorKg: 200))
  }

  @Test func unloggedTopSetIsNeverEstimatedInPlanState() {
    let result = resolveTopSet(
      targetSortOrder: 2,
      sets: [logged(sortOrder: 1, weight: 200, completed: false)]
    )

    #expect(result == unresolved(.topSetNotCompleted))
  }

  @Test func completingOrEditingPriorSetRecalculatesUnloggedBackoff() {
    let unavailable = resolveTopSet(
      targetSortOrder: 2,
      sets: [logged(sortOrder: 1, weight: nil, completed: false)]
    )
    let first = resolveTopSet(
      targetSortOrder: 2,
      sets: [logged(sortOrder: 1, weight: 200)]
    )
    let edited = resolveTopSet(
      targetSortOrder: 2,
      sets: [logged(sortOrder: 1, weight: 210)]
    )

    #expect(unavailable == unresolved(.topSetNotCompleted))
    #expect(first.resolvedKg == 170)
    #expect(edited.resolvedKg == 177.5)
  }

  @Test func disorderLoggingBackoffFirstHasNoTopSetAnchor() {
    let result = resolveTopSet(targetSortOrder: 2, sets: [])

    #expect(result == unresolved(.topSetNotCompleted))
  }

  private func resolveTopSet(
    targetSortOrder: Int,
    sets: [PctAnchorResolver.LoggedSet]
  ) -> PctAnchorResolution {
    PctAnchorResolver.resolve(
      PctAnchorResolver.Input(
        percentage: 85,
        anchor: .topSet,
        exerciseFamily: .squat,
        registeredOneRMKg: 220,
        currentE1RMKg: 225,
        exerciseID: exerciseID,
        planExerciseSortOrder: targetSortOrder,
        sameDaySets: sets
      )
    )
  }

  private func logged(
    sortOrder: Int,
    weight: Decimal?,
    reps: Int = 1,
    completed: Bool = true,
    failed: Bool = false,
    exerciseID: UUID? = nil
  ) -> PctAnchorResolver.LoggedSet {
    PctAnchorResolver.LoggedSet(
      exerciseID: exerciseID ?? self.exerciseID,
      planExerciseSortOrder: sortOrder,
      actualWeightKg: weight,
      actualReps: reps,
      completed: completed,
      failed: failed
    )
  }

  private func unresolved(_ reason: PctAnchorUnresolvedReason) -> PctAnchorResolution {
    PctAnchorResolution(resolvedKg: nil, source: .unresolved(reason))
  }
}

extension PctAnchorResolverTests {
  @Test func localTopSetDomainPrecedesLoggingAndDropDoesNotRound() {
    let slot = UUID()
    var top = logged(sortOrder: 2, weight: 101, completed: false)
    top.planExerciseID = slot
    top.setIndex = 0
    var backoff = logged(sortOrder: 2, weight: 250)
    backoff.planExerciseID = slot
    backoff.setIndex = 1
    backoff.referencesTopSet = true
    var later = backoff
    later.setIndex = 3
    later.referencesTopSet = false
    let prior = logged(sortOrder: 1, weight: 200)
    func resolve(_ sets: [PctAnchorResolver.LoggedSet], drop: Decimal? = 7.5) -> Decimal? {
      PctAnchorResolver.resolve(
        .init(
          percentage: 85, anchor: .topSet, exerciseFamily: .squat, registeredOneRMKg: nil,
          currentE1RMKg: nil, exerciseID: exerciseID, planExerciseSortOrder: 2,
          sameDaySets: sets, planExerciseID: slot, setIndex: 2, topSetDropKg: drop)
      ).resolvedKg
    }
    #expect(resolve([prior, top, backoff, later]) == nil)
    #expect(resolve([prior, backoff, later]) == 192.5)
    top = logged(sortOrder: 2, weight: 101)
    top.planExerciseID = slot
    top.setIndex = 0
    #expect(resolve([prior, top, backoff, later]) == 93.5)
    #expect(resolve([prior, top, backoff], drop: nil) == 85)
    #expect(resolve([top], drop: 101) == nil)
    #expect(resolve([top], drop: 105) == nil)
  }
}

extension PctAnchorResolverTests {
  @Test func topSetPercentageNeedsNoRegisteredFamilyAndIgnoresUnplannedRows() {
    let top = PrescribedSet(id: UUID(), setIndex: 0, weightKg: 101, reps: 3)
    let extra = PrescribedSet(id: UUID(), setIndex: 1, weightKg: 250, reps: 2)
    let warmup = PrescribedSet(
      id: UUID(), setIndex: 2, setType: .warmup, weightKg: 300, reps: 1)
    let target = PrescribedSet(
      id: UUID(), setIndex: 3, intensity: .percentage(85), percentageAnchor: .topSet,
      loadMode: .percentage, reps: 5)
    var rows = AllDaySummaryTests.rows([top, extra, warmup, target])
    for index in 0...2 { rows[index].completed = true }
    rows[1].isExtra = true
    let result = TodayWorkoutViewModel.weightSuggestion(
      forSetID: target.id, in: rows, currentE1RMKg: nil)
    #expect(result?.weightKg == 85)
  }
}

extension PctAnchorResolverTests {
  @MainActor
  @Test func referenceSetUsesOnlyTheNumberedSetIncludingSystemFills() throws {
    let key = UUID()
    let source = Exercise(
      id: UUID(), name: "划船", exerciseType: .accessory, isCompetitionLift: false,
      muscleGroups: [], equipment: [], createdAt: .distantPast)
    let sets = [1, 4, 7, 9].enumerated().map { index, number in
      PrescribedSet(
        id: UUID(), setIndex: index, setNumber: number, weightKg: index == 1 ? 101 : 250,
        reps: 3)
    }
    let target = PrescribedSet(
      id: UUID(), setIndex: 4, topSetDropKg: 7.5, refRowKey: key, refSetNumber: 4,
      refActualKg: 220, loadMode: .freeWeight, reps: 5)
    let legacy = PrescribedSet(
      id: UUID(), setIndex: 5, topSetDropKg: 10, loadMode: .freeWeight, reps: 5)
    let slot = StudentPlanExercise(
      id: UUID(), rowKey: key, exercise: source, sequenceIndex: 0,
      prescribedSets: sets + [target, legacy])
    let day = StudentPlanDay(id: UUID(), date: .now, exercises: [slot])
    var rows = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
    func resolve(_ id: UUID) -> Decimal? {
      TodayWorkoutViewModel.weightSuggestion(forSetID: id, in: rows, currentE1RMKg: nil)?.weightKg
    }
    for index in 0...3 where index != 1 { rows[index].completed = true }
    #expect(resolve(target.id) == nil)
    rows[1].completed = true
    #expect(resolve(target.id) == 93.5)
    rows[1].failed = true
    #expect(resolve(target.id) == nil)
    rows[1].failed = false
    rows[1].actualReps = 0
    #expect(resolve(target.id) == nil)
    rows[1].actualReps = 3
    rows[1].actualWeight = 7.5
    #expect(resolve(target.id) == nil)
    rows[1].actualWeight = 101
    for index in 0...3 {
      rows[index].filledBy = "hold"
      rows[index].assumed = true
    }
    #expect(resolve(target.id) == 93.5)
    #expect(resolve(legacy.id) == nil)
  }
}

extension PctAnchorResolverTests {
  @Test func referenceSetNeverOverridesCoachLoadsOrBorrowsHistory() {
    let key = UUID()
    let fixed = PrescribedSet(
      id: UUID(), setIndex: 0, weightKg: 155, intensity: .percentage(92),
      refRowKey: key, refSetNumber: 1, refActualKg: 190, percentageAnchor: .topSet,
      loadMode: .percentage)
    let range = PrescribedSet(
      id: UUID(), setIndex: 1, weightRange: 145...160, intensity: .percentage(92),
      refRowKey: key, refSetNumber: 1, refActualKg: 190, percentageAnchor: .topSet,
      loadMode: .weightRange)
    let body = PrescribedSet(
      id: UUID(), setIndex: 2, intensity: .percentage(92),
      refRowKey: key, refSetNumber: 1, refActualKg: 190, percentageAnchor: .topSet,
      loadMode: .bodyweight)
    let missing = PrescribedSet(
      id: UUID(), setIndex: 3, intensity: .percentage(92),
      refRowKey: key, refSetNumber: 1, percentageAnchor: .topSet, loadMode: .percentage)
    var rows = AllDaySummaryTests.rows([fixed, range, body, missing])
    rows[0].completed = true
    rows[0].actualReps = 5
    for row in rows {
      #expect(
        TodayWorkoutViewModel.weightSuggestion(
          forSetID: row.id, in: rows, currentE1RMKg: 250, lastLoggedWeightKg: 180,
          registeredOneRMKg: 200) == nil)
    }
  }
}

extension PctAnchorResolverTests {
  @Test func referenceSetDoesNotInventWeightsForSparseOrCheckedTargets() {
    let key = UUID()
    let sparse = PrescribedSet(
      id: UUID(), setIndex: 0, refRowKey: key, refSetNumber: 1,
      percentageAnchor: .topSet, loadMode: .percentage, reps: 5)
    let checked = PrescribedSet(
      id: UUID(), setIndex: 1, intensity: .percentage(92), refRowKey: key,
      refSetNumber: 1, refActualKg: 190, percentageAnchor: .topSet, loadMode: .percentage,
      reps: 5)
    var rows = AllDaySummaryTests.rows([sparse, checked])
    rows[1].completed = true
    for row in rows {
      #expect(
        TodayWorkoutViewModel.weightSuggestion(
          forSetID: row.id, in: rows, currentE1RMKg: nil, lastLoggedWeightKg: 150) == nil)
    }
  }
}

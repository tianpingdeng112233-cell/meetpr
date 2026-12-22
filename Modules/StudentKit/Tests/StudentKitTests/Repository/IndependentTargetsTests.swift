import CoreModels
import Foundation
import Networking
import Testing

@testable import StudentKit

private func independentTargets() throws -> StudentPlanDay {
  let fixture = intensityProjectionFixture()
  let lows: [Decimal] = [6.5, 7.5, 8]
  let highs: [Decimal] = [7.5, 8, 9]
  let sets: [PlanSet] = (1...3).map { index in
    let weight = Decimal(175 + index * 5)
    return intensityProjectionSet(
      exerciseID: fixture.tree.exercises[0].id, timestamp: .distantPast, number: index,
      legacyMode: .weight, legacyValue: 190, loadMode: .weightRange,
      rpeLow: lows[index - 1], rpeHigh: highs[index - 1],
      weightLow: weight, weightHigh: weight + 5)
  }
  let view = StudentPlanProjection.project(
    tree: TrainingPlanTree(
      plan: fixture.tree.plan, days: fixture.tree.days,
      exercises: fixture.tree.exercises, sets: sets),
    catalog: [fixture.catalogExercise], weekIndex: 1)
  return try #require(view.days.first)
}

@Test func independentRangeTargetsSurviveProjectionAndCache() throws {
  let day = try independentTargets()
  let sets = try #require(day.exercises.first?.prescribedSets)
  let decoded = try JSONDecoder().decode([PrescribedSet].self, from: JSONEncoder().encode(sets))
  #expect(decoded.map(\.intensity) == [.rpeRange(6.5, 7.5), .rpeRange(7.5, 8), .rpeRange(8, 9)])
  #expect(StudentFormatting.prescribed(decoded[2]) == "190–195kg × 5 @RPE8–9")
}

@MainActor
@Test func independentRangeSummaryAndInclusiveBounds() throws {
  let day = try independentTargets()
  let drafts = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
  let segment = try #require(AllDayExerciseSummary.build(rows: drafts).segments.first)
  #expect(segment.load == "180–185\n185–190\n190–195")
  #expect(segment.effort == "RPE 6.5–7.5\nRPE 7.5–8\nRPE 8–9")
  var row = try #require(drafts.last)
  #expect(row.actualWeight == nil)
  #expect(row.actualRPE == nil)
  row.completed = true
  for (weight, rpe, changed) in [(190, 8, false), (195, 9, false), (196, 10, true)] {
    row.actualWeight = Decimal(weight)
    row.actualRPE = Decimal(rpe)
    let actual = try #require(AllDayExerciseSummary.build(rows: [row]).segments.first)
    #expect(actual.weightChanged == changed)
    #expect(actual.effortChanged == changed)
    #expect(actual.loadChanged == changed)
  }
}

@MainActor
@Test func independentRangeTargetsSuppressSuggestionsAndNeverSeedActualEffort() throws {
  let fixture = intensityProjectionFixture()
  let exerciseID = fixture.tree.exercises[0].id
  let targets = [
    intensityProjectionSet(
      exerciseID: exerciseID, timestamp: .distantPast, number: 1, legacyMode: .weight,
      legacyValue: 190, loadMode: .weightRange, targetPct: 80, weightLow: 190, weightHigh: 195),
    intensityProjectionSet(
      exerciseID: exerciseID, timestamp: .distantPast, number: 2, legacyMode: .weight,
      legacyValue: 190, loadMode: .weightRange, targetRPE: 9, weightLow: 190, weightHigh: 195),
    intensityProjectionSet(
      exerciseID: exerciseID, timestamp: .distantPast, number: 3, legacyMode: .weight,
      legacyValue: 190, loadMode: .weightRange, rirTarget: 2, weightLow: 190, weightHigh: 195),
  ]
  let day = try #require(
    StudentPlanProjection.project(
      tree: TrainingPlanTree(
        plan: fixture.tree.plan, days: fixture.tree.days,
        exercises: fixture.tree.exercises, sets: targets),
      catalog: [fixture.catalogExercise], weekIndex: 1
    ).days.first)
  let rows = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
  #expect(rows.allSatisfy { $0.actualWeight == nil && $0.actualRPE == nil && $0.actualRIR == nil })
  #expect(rows.map(\.prescribed.intensity) == [.percentage(80), .rpe(9), .rir(2)])
  for row in rows {
    let suggestion = TodayWorkoutViewModel.weightSuggestion(
      forSetID: row.id, in: rows, currentE1RMKg: 250,
      lastLoggedWeightKg: 200, registeredOneRMKg: 250)
    #expect(suggestion == nil)
    #expect(AccessoryWeightHistory.apply(to: row, previousWeight: 200).actualWeight == nil)
  }
  let segment = try #require(AllDayExerciseSummary.build(rows: rows).segments.first)
  #expect(segment.load == "190–195")
  #expect(segment.effort == "80% · 1RM / RPE 9 / RIR 2")
  let presentation = TodayWorkoutPresentation(
    day: day, drafts: rows, references: [:], started: true)
  #expect(presentation.currentRow?.heroPrimaryText == "190–195kg")
  #expect(presentation.currentRow?.heroSecondaryIntensityText == "80% · 1RM")
}

@Test func independentRangeAndFixedWeightOverrideConflictingPercentage() {
  let outcome = SetWeightSuggestionOutcome(
    suggestion: SetWeightSuggestion(
      weightKg: 200, basis: .percentage(.registeredOneRM(anchorKg: 250))),
    unavailableReason: nil)
  let range = PrescribedSet(
    id: UUID(), setIndex: 0, weightRange: 190...195, intensity: .percentage(80),
    loadMode: .weightRange, reps: 5)
  let fixed = PrescribedSet(
    id: UUID(), setIndex: 0, weightKg: 195, intensity: .percentage(80),
    loadMode: .percentage, reps: 5)
  #expect(
    StudentFormatting.prescribed(range, percentageOutcome: outcome)
      == "190–195kg × 5 @80% · 1RM")
  #expect(
    StudentFormatting.prescribed(fixed, percentageOutcome: outcome)
      == "195kg × 5 @80% · 1RM")
}

@MainActor
@Test func independentRangeKeepsAccessoryHistoryAndLogsSeparate() throws {
  let fixture = intensityProjectionFixture()
  let day = try independentTargets()
  let exercise = try #require(day.exercises.first)
  let set = PrescribedSet(
    id: UUID(), setIndex: 0, weightRange: 190...195, intensity: .rpe(9),
    loadMode: .weightRange, reps: 5)
  let suggestion = SetWeightSuggestionRecord(
    planSetID: set.id, weightKg: 200, sourceSetLogID: UUID(), sourceLoggedDate: "2026-12-20")
  let row = TodayWorkoutViewModel.makeDraft(
    exercise: exercise, set: set, existingLogs: [], suggestions: [suggestion])
  #expect(row.actualWeight == nil)
  let accessory = TodayWorkoutSetRowDraft(
    id: set.id, planExerciseID: exercise.id, exerciseID: exercise.exercise.id,
    exerciseName: "划船", isAccessory: true, prescribed: set)
  #expect(AccessoryWeightHistory.apply(to: accessory, previousWeight: 200).actualWeight == nil)
  let log = StudentSetLog(
    id: UUID(), studentID: fixture.tree.plan.traineeID, planExerciseID: exercise.id,
    exerciseID: exercise.exercise.id, setIndex: 0, loggedAt: .distantPast,
    weightKg: 187.5, reps: 4, rpe: 8, completed: true)
  let saved = TodayWorkoutViewModel.makeDraft(
    exercise: exercise, set: set, existingLogs: [log], suggestions: [suggestion])
  #expect(saved.actualWeight == 187.5)
  #expect(saved.actualRPE == 8)
  #expect(saved.prescribed.rpe == 9)
  #expect(saved.prescribed.weightRange == 190...195)
}

@MainActor
@Test func canonicalBodyweightDisplaysEffortWithoutRecordingIt() throws {
  let day = try independentTargets()
  let exercise = try #require(day.exercises.first)
  let efforts: [PrescribedIntensity] = [.rpe(8), .rir(2), .rpeRange(7, 9), .percentage(80)]
  for effort in efforts {
    let set = PrescribedSet(
      id: UUID(), setIndex: 0, intensity: effort, percentageAnchor: .e1RM,
      loadMode: .bodyweight, reps: 5)
    let draft = TodayWorkoutViewModel.makeDraft(exercise: exercise, set: set, existingLogs: [])
    #expect(draft.actualRPE == nil)
    #expect(draft.actualRIR == nil)
    #expect(draft.actualWeight == nil)
    #expect(draft.prescribed.intensity == effort)
    if case .percentage = effort {
      #expect(StudentFormatting.prescribed(set).contains("80% · e1RM"))
    }
  }
}

@MainActor
@Test func recordedButMissingRangeValuesAreNotWithinBounds() throws {
  let day = try independentTargets()
  let drafts = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
  var row = try #require(drafts.first)
  row.loggedSetID = UUID()
  let segment = try #require(AllDayExerciseSummary.build(rows: [row]).segments.first)
  #expect(segment.weightChanged)
  #expect(segment.effortChanged)
  #expect(segment.loadChanged)
}

@MainActor
@Test func topSetDropPreservesEffortAndOnlyHidesTheFinalCompatibilityLine() throws {
  let fixture = intensityProjectionFixture()
  let notes = [
    "慢下放\n顶组 -10 kg", "顶组 -7.5 kg", "顶组 -10 kg\n保留", "顶组 -10.0 kg",
    "  原文 ·\n顶组 -7.5 kg", "顶组 -10 kg",
  ]
  let drops: [Decimal?] = [10, 7.5, 10, 10, 7.5, nil]
  let sets = notes.enumerated().map { index, note in
    PlanSet(
      id: UUID(), planExerciseID: fixture.tree.exercises[0].id, setNumber: index + 1,
      targetReps: 5, intensityMode: .rpe, targetValue: 10, loadMode: .freeWeight,
      topSetDropKg: drops[index],
      targetRPE: index == 0 ? 7 : nil, rirTarget: index == 1 ? 2 : nil,
      setType: .working, coachNote: note, createdAt: .distantPast)
  }
  let day = try #require(
    StudentPlanProjection.project(
      tree: TrainingPlanTree(
        plan: fixture.tree.plan, days: fixture.tree.days,
        exercises: fixture.tree.exercises, sets: sets),
      catalog: [fixture.catalogExercise], weekIndex: 1
    ).days.first)
  let prescribed = try #require(day.exercises.first?.prescribedSets)
  let restored = try JSONDecoder().decode(
    [PrescribedSet].self, from: JSONEncoder().encode(prescribed))
  #expect(restored.map(\.coachNote) == notes)
  #expect(
    restored.map(\.visibleCoachNote) == [
      "慢下放", nil, notes[2], notes[3], "  原文 ·", notes[5],
    ])
  #expect(restored.map(\.hasUnspecifiedLoad) == [false, false, false, false, false, true])
  #expect(restored[0].intensity == .rpe(7))
  #expect(restored[1].intensity == .rir(2))
  let rows = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
  let presentation = TodayWorkoutPresentation(
    day: day, drafts: rows, references: [:], started: true)
  #expect(presentation.accessoryExercise(isEditable: true) == nil)
}

import CoreModels
import Foundation
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor
@Test func bodyweightRowShowsOneEditableWeightAndTargetUntilChecked() throws {
  let sets = AllDaySummaryTests.sets(3, reps: 10, intensity: .rir(2), load: .bodyweight)
  let name = studentCopy("自重", traditional: "自重", english: "BW")
  for var draft in AllDaySummaryTests.rows(sets) {
    let pending = AllDaySetRow(draft: draft, viewModel: nil, editable: true, onVideo: {})
    let inspected = try pending.inspect()
    _ = try inspected.find(text: name)
    _ = try inspected.find(text: "＋ kg")
    _ = try inspected.find(text: "RIR 2")
    let weight = try inspected.find(viewWithAccessibilityIdentifier: "allDay.row.\(draft.id)")
      .button()
    #expect(try weight.labelView().findAll(ViewType.Button.self).isEmpty)
    let spoken = studentCopy("自重，加负重", traditional: "自重，加負重", english: "Bodyweight, add weight")
    #expect(try weight.accessibilityLabel().string() == spoken)

    draft.completed = true
    let checked = AllDaySetRow(draft: draft, viewModel: nil, editable: true, onVideo: {})
    _ = try checked.inspect().find(text: name)
    _ = try checked.inspect().find(text: "RIR —")
    _ = try checked.inspect().find(
      text: StudentStrings.replacing(.allDayOriginal, values: ["RIR 2"]))
    #expect((try? checked.inspect().find(text: "＋ kg")) == nil)
  }
}

@MainActor
@Test func bodyweightRowAllowsEditingAfterCheckAndSpeaksTheLoad() throws {
  var draft = AllDaySummaryTests.rows(AllDaySummaryTests.sets(1, load: .bodyweight))[0]
  draft.completed = true
  draft.actualWeight = 10
  let row = AllDaySetRow(draft: draft, viewModel: nil, editable: true, onVideo: {})
  let inspected = try row.inspect()
  let weight = try inspected.find(viewWithAccessibilityIdentifier: "allDay.row.\(draft.id)")
    .button()
  #expect(!weight.isDisabled())
  let spoken = studentCopy(
    "自重加 10 千克", traditional: "自重加 10 千克", english: "Bodyweight plus 10 kilograms")
  #expect(try weight.accessibilityLabel().string() == spoken)
  _ = try weight.labelView().find(text: "+10")
  _ = try weight.labelView().find(text: "kg")
  #expect(try weight.labelView().findAll(AllDayOriginalValue.self).isEmpty)
  #expect((try? inspected.find(text: "＋ kg")) == nil)
}

@MainActor
@Test func bodyweightRowKeepsLegacyRepsAndEffortForZeroAndNil() throws {
  let set = PrescribedSet(
    id: UUID(), setIndex: 0, intensity: .rpe(10), reps: 10, coachNote: "自重 · 慢下放")
  var draft = AllDaySummaryTests.rows([set])[0]
  draft.loggedSetID = UUID()
  draft.failed = true
  draft.actualRPE = 9
  draft.actualReps = 8
  for weight: Decimal? in [0, nil] {
    draft.actualWeight = weight
    let row = AllDaySetRow(draft: draft, viewModel: nil, editable: true, onVideo: {})
    let inspected = try row.inspect()
    _ = try inspected.find(text: studentCopy("自重", traditional: "自重", english: "BW"))
    _ = try inspected.find(text: "8/10")
    _ = try inspected.find(text: "RPE 9")
    #expect((try? inspected.find(text: "＋ kg")) == nil)
    let summary = AllDayExerciseSummary.build(rows: [draft], locale: Locale(identifier: "en"))
    #expect(summary.segments.map(\.load) == ["BW"])
    #expect(summary.segments.map(\.effort) == ["RPE 9"])
    #expect(summary.segments.map(\.reps) == ["1×8/10"])
  }
}

@MainActor
@Test func bodyweightRowHandlesReadOnlyAndPounds() throws {
  var draft = AllDaySummaryTests.rows(AllDaySummaryTests.sets(1, load: .bodyweight))[0]
  draft.actualWeight = 0
  let readOnly = AllDaySetRow(draft: draft, viewModel: nil, editable: false, onVideo: {})
  _ = try readOnly.inspect().find(text: studentCopy("自重", traditional: "自重", english: "BW"))
  #expect((try? readOnly.inspect().find(text: "＋ kg")) == nil)
  draft.actualWeight = 10
  let pounds = try AllDayWeightValue(draft: draft, unit: .lb).inspect()
  _ = try pounds.find(text: "+22")
  _ = try pounds.find(text: "lb")
}

@MainActor
@Test func bodyweightRowKeepsWarmupsAndOtherWeightModes() throws {
  for mode: PlanLoadMode in [.bodyweight, .fixedWeight, .freeWeight] {
    var draft = AllDaySummaryTests.rows(AllDaySummaryTests.sets(1, weight: 10, load: mode))[0]
    draft.isWarmup = mode == .bodyweight
    let weight = try AllDayWeightValue(draft: draft, unit: .kg).inspect()
    _ = try weight.find(text: "10")
    _ = try weight.find(text: "kg")
    let cell = WorkoutKeypadCell.allDayCells(draft: draft)[0]
    #expect(cell.inlineTitle == StudentStrings.localized(.keypadWeight) + " kg")
    #expect(cell.placeholder(nil, value: "") == nil)
  }
}

@MainActor
@Test func bodyweightRowSpeaksTheFoldedLoadAndWrapsAfterSlashes() throws {
  let loads: [Decimal] = [5, 10, 12, 15, 20, 25]
  let sets = loads.flatMap { AllDaySummaryTests.sets(1, weight: $0, load: .bodyweight) }
  let group = AllDayExercise(id: UUID(), rows: AllDaySummaryTests.rows(sets), node: .pending)
  let block = AllDayExerciseBlock(
    group: group, note: "", expanded: false, hidesName: false, viewModel: nil,
    editable: true, onExpand: {}, onVideo: { _ in }, onNote: { _ in }, onRemove: {})
  let header = try block.inspect().find(
    viewWithAccessibilityIdentifier: "allDay.expand.\(group.id)"
  ).button()
  let spoken = try header.accessibilityValue().string()
  #expect(spoken.contains(StudentStrings.localized(.loadTypeBodyweight)), "\(spoken)")
  let weight = try header.labelView().findAll(ViewType.Text.self).compactMap { try? $0.string() }
  let suffix = "+5/\u{200B}10/\u{200B}12/\u{200B}15/\u{200B}20/\u{200B}25"
  #expect(weight.contains { $0.hasSuffix(suffix) }, "\(weight)")
}

@MainActor
@Test func bodyweightRowStillShowsTargetsAfterClearingAnUncheckedLoad() throws {
  let targets: [(PrescribedIntensity, String)] = [
    (.rir(2), "RIR 2"), (.rpe(9), "RPE 9"), (.rpeRange(7, 8), "RPE 7–8"),
  ]
  for (target, expected) in targets {
    let sets = AllDaySummaryTests.sets(1, intensity: target, load: .bodyweight)
    var draft = AllDaySummaryTests.rows(sets)[0]
    draft.loggedSetID = UUID()
    draft.actualRPE = nil
    let row = AllDaySetRow(draft: draft, viewModel: nil, editable: true, onVideo: {})
    _ = try row.inspect().find(text: expected)
    _ = try AllDayWeightValue(draft: draft, unit: .lb).inspect().find(text: "＋ lb")
  }
}

@MainActor
@Test(arguments: [true, false])
func bodyweightExtraFollowsOnlyTheLastPlannedWorkSet(lastIsBodyweight: Bool) throws {
  let sets = (0...1).map { index in
    PrescribedSet(
      id: UUID(), setIndex: index,
      loadMode: (index == 1) == lastIsBodyweight ? .bodyweight : .freeWeight, reps: 10)
  }
  let exercise = Exercise(
    id: UUID(), name: "Row", exerciseType: .accessory, isCompetitionLift: false,
    muscleGroups: [], equipment: [], createdAt: .distantPast)
  let slot = StudentPlanExercise(
    id: UUID(), exercise: exercise, sequenceIndex: 0, prescribedSets: sets)
  var rows = sets.map { TodayWorkoutViewModel.makeDraft(exercise: slot, set: $0, existingLogs: []) }
  let extra = try #require(StudentAddedRows.extra(exercise: slot, drafts: rows))
  rows.append(extra)
  let second = try #require(StudentAddedRows.extra(exercise: slot, drafts: rows))
  var warmup = extra
  warmup.isWarmup = true
  rows.append(warmup)
  let title =
    lastIsBodyweight
    ? StudentStrings.replacing(.loadTypeExtraWeight, values: ["lb"])
    : StudentStrings.localized(.keypadWeight) + " lb"
  let cell = WorkoutKeypadCell.allDayCells(draft: second, unit: .lb, rows: rows)[0]
  #expect(cell.inlineTitle == title)
  let ordinary = StudentStrings.localized(.keypadWeight) + " kg"
  #expect(WorkoutKeypadCell.allDayCells(draft: warmup, rows: rows)[0].inlineTitle == ordinary)
  var student = extra
  student.studentAddedDayID = UUID()
  #expect(WorkoutKeypadCell.allDayCells(draft: student, rows: rows)[0].inlineTitle == ordinary)
  let summary = AllDayExerciseSummary.build(rows: rows, locale: Locale(identifier: "en"))
  let expected = lastIsBodyweight ? "Self-selected / BW×2" : "BW / Self-selected / —"
  #expect(summary.segments.map(\.load) == [expected])
}

@MainActor
@Test func bodyweightExtraKeepsOneLoadWhenRepsChange() throws {
  let sets = AllDaySummaryTests.sets(2, reps: 10, weight: 55, load: .bodyweight)
  let exercise = Exercise(
    id: UUID(), name: "Row", exerciseType: .accessory, isCompetitionLift: false,
    muscleGroups: [], equipment: [], createdAt: .distantPast)
  let slot = StudentPlanExercise(
    id: UUID(), exercise: exercise, sequenceIndex: 0, prescribedSets: sets)
  var rows = sets.map { TodayWorkoutViewModel.makeDraft(exercise: slot, set: $0, existingLogs: []) }
  var extra = try #require(
    StudentAddedRows.extra(exercise: slot, drafts: rows, copyLastVisible: true))
  #expect(extra.actualWeight == 55)
  extra.actualReps = 8
  rows.append(extra)
  let summary = AllDayExerciseSummary.build(rows: rows, locale: Locale(identifier: "zh-Hans"))
  #expect(summary.segments.map(\.reps) == ["2×10", "1×8"])
  #expect(summary.segments.map(\.load).filter { !$0.isEmpty } == ["自重+55"])
  rows[0].completed = true
  rows[0].actualWeight = 5
  rows[1].completed = true
  rows[1].actualWeight = 10
  rows[2].actualWeight = nil
  let varied = AllDayExerciseSummary.build(rows: rows, locale: Locale(identifier: "en"))
  #expect(varied.segments.map(\.load).filter { !$0.isEmpty } == ["BW+5/10/0"])
}

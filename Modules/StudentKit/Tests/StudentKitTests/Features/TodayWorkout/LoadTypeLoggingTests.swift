import CoreModels
import Foundation
import Testing

@testable import StudentKit

@MainActor
@Test func loadTypeBodyweightAcceptsEmptyAndPreservesExtraWeight() throws {
  var row = loadTypeRow(mode: .bodyweight)
  #expect(row.isBodyweight)
  #expect(row.input.weight == "0")
  #expect(!row.draft.completed)
  row.input.weight = ""
  #expect(row.isWritable)
  #expect(row.weightKg == 0)
  row.input.weight = "12.5"
  #expect(row.isWritable && row.weightKg == 12.5)
  row.input.weight = "invalid"
  #expect(!row.isWritable)
}

@MainActor
@Test func loadTypeFreeWeightOverridesLegacyMarkerAndRequiresActualWeight() {
  var row = loadTypeRow(mode: .freeWeight, note: "自重")
  #expect(!row.isBodyweight)
  #expect(!row.isWritable)
  row.input.weight = "25"
  #expect(row.isWritable && row.weightKg == 25)
}

@MainActor
@Test func loadTypeLegacyBodyweightRetainsOtherCoachCuesAndExtraWeight() {
  var row = loadTypeRow(mode: nil, note: "自重 · 慢下放", rpe: 10)
  #expect(row.isBodyweight && row.isWritable)
  #expect(row.extraNote == "慢下放")
  row.input.weight = "10"
  #expect(row.weightKg == 10)
}

@MainActor
private func loadTypeRow(mode: PlanLoadMode?, note: String? = nil, rpe: Decimal = 8) -> AccessoryRow
{
  let exercise = Exercise(
    id: UUID(), name: "Row", exerciseType: .accessory, isCompetitionLift: false,
    muscleGroups: [], equipment: [], createdAt: .distantPast)
  let planExercise = StudentPlanExercise(
    id: UUID(), exercise: exercise, sequenceIndex: 0,
    prescribedSets: [
      PrescribedSet(
        id: UUID(), setIndex: 0, intensity: .rpe(rpe), loadMode: mode, reps: 15,
        coachNote: note)
    ])
  let draft = TodayWorkoutViewModel.makeDraft(
    exercise: planExercise, set: planExercise.prescribedSets[0], existingLogs: [])
  return AccessoryRow(draft: draft, previous: nil, unit: .kg)
}

@MainActor
@Test func loadTypeCompletionPersistsNullableFreeWeight() async throws {
  let fixture = await loadTypeFixture(mode: .freeWeight)
  #expect(await fixture.model.commitSet(rowIndex: 0))
  #expect(fixture.model.currentDrafts?.first?.completed == true)
  #expect(fixture.model.actionErrorMessage == nil)
  #expect(
    try await fixture.logs.fetchLogsForExercise(
      studentID: StudentDemoSeed.studentID, planExerciseID: fixture.exerciseID
    ).count == 1)
  fixture.model.updateWeight(rowIndex: 0, weight: 25)
  #expect(await fixture.model.commitSet(rowIndex: 0))
  #expect(fixture.model.currentDrafts?.first?.actualWeight == 25)
}

@MainActor
@Test func loadTypeQuickLogCannotBypassRequiredWeight() async throws {
  let fixture = await loadTypeFixture(mode: .freeWeight)
  let plan = try #require(fixture.model.makeQuickLogPlan())
  #expect(
    await fixture.model.quickLog(plan: plan) == .partialFailure(writtenCount: 0, failedIndex: 0))
  #expect(
    try await fixture.logs.fetchLogsForExercise(
      studentID: StudentDemoSeed.studentID, planExerciseID: fixture.exerciseID
    ).isEmpty)
}

@MainActor
@Test func loadTypeBodyweightSaveReloadAndOverwritePreserveWeight() async throws {
  let fixture = await loadTypeFixture(mode: .bodyweight)
  var row = AccessoryRow(
    draft: try #require(fixture.model.currentDrafts?.first), previous: nil, unit: .kg)
  #expect(await fixture.model.saveAccessoryRow(row))
  await fixture.model.load(dayID: fixture.dayID, studentID: StudentDemoSeed.studentID)
  row = AccessoryRow(
    draft: try #require(fixture.model.currentDrafts?.first), previous: nil, unit: .kg)
  #expect(row.draft.completed && row.weightKg == 0)
  row.input.weight = "12.5"
  #expect(await fixture.model.saveAccessoryRow(row))
  let saved = try #require(
    try await fixture.logs.fetchLogsForExercise(
      studentID: StudentDemoSeed.studentID, planExerciseID: fixture.exerciseID
    ).first)
  #expect(saved.weightKg == 12.5 && saved.completed)
}

@MainActor
@Test func loadTypeMainLiftUsesSameExplicitWeightRecording() async throws {
  let fixture = await loadTypeFixture(mode: .freeWeight, exerciseType: .mainLift)
  var row = AccessoryRow(
    draft: try #require(fixture.model.currentDrafts?.first), previous: nil, unit: .kg)
  row.input.weight = "20"
  #expect(await fixture.model.saveAccessoryRow(row))
  #expect(fixture.model.currentDrafts?.first?.completed == true)
}

@MainActor
private func loadTypeFixture(
  mode: PlanLoadMode, exerciseType: ExerciseType = .accessory, sets: [PrescribedSet]? = nil
) async -> LoadTypeFixture {
  let now = Date(timeIntervalSince1970: 1_768_262_400)
  let exercise = Exercise(
    id: UUID(), name: "Row", exerciseType: exerciseType, isCompetitionLift: false,
    muscleGroups: [], equipment: [], createdAt: now)
  let planExercise = StudentPlanExercise(
    id: UUID(), exercise: exercise, sequenceIndex: 0,
    prescribedSets: sets ?? [PrescribedSet(id: UUID(), setIndex: 0, loadMode: mode, reps: 15)])
  let day = StudentPlanDay(id: UUID(), date: now, exercises: [planExercise])
  let plan = StudentPlanView(cycleID: UUID(), weekIndex: 1, startDate: now, days: [day])
  let logs = InMemoryStudentTrainingLogRepository()
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(
      store: TestStudentPlanStore(seed: [StudentDemoSeed.studentID: plan]), now: { now }),
    logs: logs, now: { now })
  await model.load(dayID: day.id, studentID: StudentDemoSeed.studentID)
  return LoadTypeFixture(model: model, logs: logs, exerciseID: planExercise.id, dayID: day.id)
}

private struct LoadTypeFixture {
  let model: TodayWorkoutViewModel
  let logs: InMemoryStudentTrainingLogRepository
  let exerciseID: UUID
  let dayID: UUID

  @MainActor
  func reloadAfterSaving(weight: Decimal?) async throws -> TodayWorkoutSetRowDraft {
    let student = StudentDemoSeed.studentID
    for _ in 0..<100 {
      let saved = try await logs.fetchLogsForExercise(
        studentID: student, planExerciseID: exerciseID)
      if let first = saved.first, first.weightKg == weight { break }
      try await Task.sleep(for: .milliseconds(5))
    }
    let saved = try await logs.fetchLogsForExercise(studentID: student, planExerciseID: exerciseID)
    let log = try #require(saved.first)
    #expect(log.weightKg == weight)
    await model.load(dayID: dayID, studentID: student)
    return try #require(model.currentDrafts?.first)
  }
}

@Test func actualRIRSurvivesLogCodableRoundTrip() throws {
  let log = StudentSetLog(
    id: UUID(), studentID: UUID(), planExerciseID: UUID(), setIndex: 0,
    loggedAt: .distantPast, weightKg: 20, reps: 10, completed: true)
  let encoder = JSONEncoder()
  var object = try #require(
    JSONSerialization.jsonObject(with: encoder.encode(log)) as? [String: Any])
  object["actualRir"] = 2
  let decoded = try JSONDecoder().decode(
    StudentSetLog.self, from: JSONSerialization.data(withJSONObject: object))
  let saved = try #require(
    JSONSerialization.jsonObject(with: encoder.encode(decoded)) as? [String: Any])
  #expect(saved["actualRir"] as? Int == 2)
}

@MainActor
@Test func accessoryEffortSwitchClearsOnlyUnrecordedEffortAndPreservesSavedRIR() {
  var row = loadTypeRow(mode: .bodyweight)
  row.input.weight = "20"
  row.input.reps = "12"
  row.input.rpe = "8"
  row.switchEffort(to: .rir)
  #expect(row.input.weight == "20" && row.input.reps == "12" && row.input.rpe.isEmpty)
  row.input.rpe = "2"
  #expect(row.rir == 2 && row.rpe == nil && row.isWritable)
  row.input.rpe = "0"
  #expect(row.rir == 0 && row.isWritable)
  row.input.rpe = "2.5"
  #expect(!row.isWritable)
  var saved = row.draft
  saved.loggedSetID = UUID()
  saved.completed = true
  saved.actualRIR = 2
  saved.actualRPE = nil
  var recorded = AccessoryRow(draft: saved, previous: nil, unit: .kg)
  recorded.switchEffort(to: .rpe)
  #expect(recorded.input.effortMode == .rir && recorded.input.rpe == "2")
}

@MainActor
@Test func accessoryActualRIRSaveAndReloadKeepsOriginalMetric() async throws {
  let fixture = await loadTypeFixture(mode: .bodyweight)
  var row = AccessoryRow(
    draft: try #require(fixture.model.currentDrafts?.first), previous: nil, unit: .kg)
  row.switchEffort(to: .rir)
  row.input.rpe = "2"
  #expect(await fixture.model.saveAccessoryRow(row))
  await fixture.model.load(dayID: fixture.dayID, studentID: StudentDemoSeed.studentID)
  let reloaded = AccessoryRow(
    draft: try #require(fixture.model.currentDrafts?.first), previous: nil, unit: .kg)
  #expect(reloaded.input.effortMode == .rir && reloaded.input.rpe == "2")
  #expect(reloaded.draft.actualRPE == nil && reloaded.draft.actualRIR == 2)
}

@MainActor
@Test(arguments: [true, false])
func bodyweightKeypadClearsSavedLoad(advance: Bool) async throws {
  let fixture = await loadTypeFixture(mode: .bodyweight)
  let model = fixture.model
  model.updateWeight(rowIndex: 0, weight: 10)
  try #require(await model.saveAllDayRow(rowIndex: 0))
  let row = try #require(model.currentDrafts?.first)
  let pad = WorkoutKeypadSession()
  pad.openAllDay(draft: row, viewModel: model, field: .weight)
  try #require(pad.previewText == "10")
  pad.update("")
  if advance { pad.commit("") } else { pad.dismiss() }
  #expect(model.currentDrafts?.first?.actualWeight == nil)
  let reloaded = try await fixture.reloadAfterSaving(weight: nil)
  #expect(reloaded.actualWeight == nil)
  #expect(reloaded.hasSavedRecord)
}

@MainActor
@Test func bodyweightKeypadUsesExtraWeightTitleAndEmptyPlaceholder() {
  var draft = loadTypeRow(mode: .bodyweight).draft
  for unit in [UnitPreference.kg, .lb] {
    let suffix = unit == .kg ? "kg" : "lb"
    let title = studentCopy(
      "额外负重 " + suffix, traditional: "額外負重 " + suffix, english: "Extra weight " + suffix)
    for weight: Decimal? in [nil, 0, 10] {
      draft.actualWeight = weight
      let cell = WorkoutKeypadCell.allDayCells(draft: draft, unit: unit)[0]
      #expect(cell.inlineTitle == title)
      #expect(
        cell.context
          == studentCopy(
            "Row · 第 1 组 · " + title, traditional: "Row · 第 1 組 · " + title,
            english: "Row · Set 1 · " + title))
      if weight == 10 {
        #expect(cell.value == (unit == .kg ? "10" : "22"))
        #expect(cell.placeholder(nil, value: cell.value) == nil)
      } else {
        #expect(cell.value.isEmpty)
        #expect(
          cell.placeholder(nil, value: cell.value)
            == studentCopy("自重", traditional: "自重", english: "BW"))
      }
    }
  }
}

@MainActor
@Test func bodyweightKeypadAddsLoadAfterCheckWithoutRecordingTargetRIR() async throws {
  let sets = AllDaySummaryTests.sets(3, reps: 10, intensity: .rir(2), load: .bodyweight)
  let fixture = await loadTypeFixture(mode: .bodyweight, sets: sets)
  let model = fixture.model
  await model.cycleSetResult(id: sets[0].id)
  let row = try #require(model.currentDrafts?.first)
  #expect(row.completed && row.actualRIR == nil && row.actualWeight == nil)
  let pad = WorkoutKeypadSession()
  pad.openAllDay(draft: row, viewModel: model, field: .weight)
  try #require(pad.previewText == "")
  pad.update("10")
  pad.dismiss()
  #expect(model.currentDrafts?.first?.actualWeight == 10)
  let reloaded = try await fixture.reloadAfterSaving(weight: 10)
  #expect(reloaded.completed && reloaded.actualWeight == 10)
  #expect(reloaded.actualReps == 10 && reloaded.actualRIR == nil && reloaded.actualRPE == nil)
}

@MainActor
@Test func bodyweightWholeExerciseCheckLeavesWeightAndTargetRIREmpty() async throws {
  let sets = AllDaySummaryTests.sets(3, reps: 10, intensity: .rir(2), load: .bodyweight)
  let fixture = await loadTypeFixture(mode: .bodyweight, sets: sets)
  try #require(await fixture.model.toggleAllDayExercise(fixture.exerciseID))
  let logs = try await fixture.logs.fetchLogsForExercise(
    studentID: StudentDemoSeed.studentID, planExerciseID: fixture.exerciseID)
  #expect(logs.count == 3)
  #expect(logs.allSatisfy { $0.completed && $0.weightKg == nil && $0.actualRIR == nil })
  let rows = try #require(fixture.model.currentDrafts)
  let summary = AllDayExerciseSummary.build(rows: rows, locale: studentTestLocale)
  #expect(summary.segments.map(\.load) == [studentCopy("自重", traditional: "自重", english: "BW")])
}

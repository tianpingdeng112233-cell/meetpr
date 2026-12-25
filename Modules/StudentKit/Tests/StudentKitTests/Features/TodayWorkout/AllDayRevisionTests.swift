import CoreModels
import Foundation
import Testing

@testable import StudentKit

@MainActor
@Test func allDayStartsCollapsedAndCompletingAnExerciseExpandsTheNext() async throws {
  let plan = StudentAddedTestPlan.unsettledDemo()
  let original = plan.days[0]
  let exercise = try #require(original.exercises.first)
  let secondSlot = StudentPlanExercise(
    id: UUID(), exercise: exercise.exercise, sequenceIndex: 1,
    prescribedSets: [PrescribedSet(id: UUID(), setIndex: 0, weightKg: 50, reps: 5)])
  let day = StudentPlanDay(
    id: original.id, date: original.date,
    exercises: [exercise, secondSlot])
  let twoExercisePlan = StudentPlanView(
    cycleID: plan.cycleID, weekIndex: 1,
    startDate: day.date, days: [day])
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(
      store: TestStudentPlanStore(seed: [StudentDemoSeed.studentID: twoExercisePlan])),
    logs: InMemoryStudentTrainingLogRepository())
  await model.load(dayID: day.id, studentID: StudentDemoSeed.studentID)
  let first = try #require(model.allDaySheet.first?.id)
  let second = try #require(model.allDaySheet.dropFirst().first?.id)
  #expect(model.expandedAllDayExerciseID == nil)
  #expect(model.allDaySheet.first?.node == .current)
  model.toggleAllDayExpansion(first)
  #expect(model.expandedAllDayExerciseID == first)
  model.toggleAllDayExpansion(second)
  #expect(model.expandedAllDayExerciseID == second)
  model.toggleAllDayExpansion(second)
  #expect(model.expandedAllDayExerciseID == nil)
  model.toggleAllDayExpansion(first)
  #expect(await model.toggleAllDayExercise(first))
  #expect(model.expandedAllDayExerciseID == second)
  #expect(model.allDaySheet[1].node == .current)
  #expect(await model.toggleAllDayExercise(second))
  #expect(model.expandedAllDayExerciseID == nil)
  model.toggleAllDayExpansion(first)
  #expect(model.expandedAllDayExerciseID == first)
  #expect(model.allDaySheet.first?.node == .completed)
  #expect(await model.toggleAllDayExercise(first))
  #expect(model.expandedAllDayExerciseID == nil)
  #expect(model.allDaySheet.first?.node == .completed)
}

@MainActor
@Test func allDayTopSetPercentagePrefillsAfterCompletionAndSavesDisplayedWeight() async throws {
  let original = StudentAddedTestPlan.unsettledDemo().days[0]
  let exercise = try #require(original.exercises.first?.exercise)
  let top = StudentPlanExercise(
    id: UUID(), exercise: exercise, sequenceIndex: 0,
    prescribedSets: [PrescribedSet(id: UUID(), setIndex: 0, weightKg: 150, reps: 1)])
  let backoff = StudentPlanExercise(
    id: UUID(), exercise: exercise, sequenceIndex: 1,
    prescribedSets: [
      PrescribedSet(
        id: UUID(), setIndex: 0, intensity: .percentage(60),
        percentageAnchor: .topSet, loadMode: .percentage, reps: 5)
    ])
  let day = StudentPlanDay(id: UUID(), date: original.date, exercises: [top, backoff])
  let plan = StudentPlanView(cycleID: UUID(), weekIndex: 1, startDate: day.date, days: [day])
  let logs = InMemoryStudentTrainingLogRepository()
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(
      store: TestStudentPlanStore(seed: [StudentDemoSeed.studentID: plan])), logs: logs)
  await model.load(dayID: day.id, studentID: StudentDemoSeed.studentID)
  #expect(model.currentDrafts?[1].actualWeight == nil)
  #expect(await model.toggleAllDayExercise(top.id))
  #expect(model.currentDrafts?[1].actualWeight == 90)
  model.updateWeight(rowIndex: 0, weight: 160)
  #expect(await model.saveAllDayRow(rowIndex: 0))
  #expect(model.currentDrafts?[1].actualWeight == 95)
  #expect(await model.completeCurrentDay())
  #expect(
    model.currentDrafts?.first { $0.planExerciseID == backoff.id && $0.filledBy == "hold" }?
      .actualWeight == 95)
}

@MainActor
@Test func allDayCompletionSkipsBlankExtraAndAllowsAnEmptyDay() async throws {
  let original = StudentAddedTestPlan.unsettledDemo().days[0]
  let exercise = try #require(original.exercises.first?.exercise)
  let slot = StudentPlanExercise(
    id: UUID(), exercise: exercise, sequenceIndex: 0,
    prescribedSets: [PrescribedSet(id: UUID(), setIndex: 0)])
  for exercises in [[slot], []] {
    let day = StudentPlanDay(id: UUID(), date: original.date, exercises: exercises)
    let plan = StudentPlanView(cycleID: UUID(), weekIndex: 1, startDate: day.date, days: [day])
    let logs = InMemoryStudentTrainingLogRepository()
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(
        store: TestStudentPlanStore(seed: [StudentDemoSeed.studentID: plan])), logs: logs)
    await model.load(dayID: day.id, studentID: StudentDemoSeed.studentID)
    if !exercises.isEmpty { model.addExtraSet(exerciseID: slot.id) }
    #expect(model.completionWrites.count == exercises.count)
    #expect(await model.completeCurrentDay())
    #expect(model.completionPhase == .celebration)
    let saved = try await logs.fetchAllLogs(
      studentID: StudentDemoSeed.studentID,
      in: Date.distantPast...Date.distantFuture)
    #expect(saved.planned.isEmpty)
    #expect(model.currentDrafts?.filter { $0.filledBy == "hold" }.count == exercises.count)
    #expect(saved.added.isEmpty)
  }
}

@MainActor
@Test func allDayLoadedCompletedExerciseStaysCollapsedUntilExplicitlyReopened() async throws {
  let plan = StudentAddedTestPlan.unsettledDemo()
  let day = plan.days[0]
  let first = try #require(day.exercises.first)
  let logs = InMemoryStudentTrainingLogRepository()
  for set in first.prescribedSets {
    _ = try await logs.recordSet(
      StudentSetLog(
        id: UUID(), studentID: StudentDemoSeed.studentID,
        planExerciseID: first.id, setIndex: set.setIndex, loggedAt: day.date,
        weightKg: 90, reps: 4, completed: true))
  }
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(
      store: TestStudentPlanStore(seed: [StudentDemoSeed.studentID: plan])), logs: logs)
  await model.load(dayID: day.id, studentID: StudentDemoSeed.studentID)
  #expect(model.allDaySheet.first?.node == .completed)
  #expect(model.expandedAllDayExerciseID == nil)
  #expect(await model.toggleAllDayExercise(first.id))
  #expect(model.allDaySheet.first?.node == .completed)
  #expect(model.expandedAllDayExerciseID == first.id)
  #expect(model.currentDrafts?.first?.actualWeight == 90)
}

@MainActor
@Test func allDayPoundEditingStoresMetricAndRestoresLastLegalWeight() async throws {
  let plan = StudentAddedTestPlan.unsettledDemo()
  let day = plan.days[0]
  let student = StudentDemoSeed.studentID
  let profile = OnboardingProfile(
    userId: student, unitPreference: .lb,
    createdAt: day.date, updatedAt: day.date)
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(
      store: TestStudentPlanStore(seed: [student: plan])),
    logs: InMemoryStudentTrainingLogRepository(),
    onboarding: InMemoryOnboardingRepository(studentId: student, seed: profile))
  await model.load(dayID: day.id, studentID: student)
  let row = try #require(model.currentDrafts?.first)
  let keypad = WorkoutKeypadSession()
  keypad.openAllDay(draft: row, viewModel: model, field: .weight)
  keypad.update("220.5")
  keypad.dismiss()
  #expect(model.currentDrafts?.first?.actualWeight == 100.02)
  let edited = try #require(model.currentDrafts?.first)
  keypad.openAllDay(draft: edited, viewModel: model, field: .weight)
  keypad.update("")
  keypad.dismiss()
  #expect(model.currentDrafts?.first?.actualWeight == 100.02)
}

@MainActor
@Test func allDayEffortChoiceSurvivesReloadAndIsolatesAccountsAndExercises() async throws {
  let suite = "effort-test-" + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let student = UUID()
  let otherStudent = UUID()
  let plan = StudentAddedTestPlan.unsettledDemo()
  let repository = InMemoryStudentPlanRepository(
    store: TestStudentPlanStore(seed: [student: plan, otherStudent: plan]))
  let model = TodayWorkoutViewModel(
    plans: repository, logs: InMemoryStudentTrainingLogRepository(), effortDefaults: defaults)
  await model.load(dayID: plan.days[0].id, studentID: student)
  let row = try #require(AllDaySummaryTests.rows(AllDaySummaryTests.sets(1, weight: 100)).first)
  #expect(model.previousAllDayEffort(for: row) == nil)
  model.rememberAllDayEffort(.rir, for: row)
  let restored = TodayWorkoutViewModel(
    plans: repository, logs: InMemoryStudentTrainingLogRepository(), effortDefaults: defaults)
  await restored.load(dayID: plan.days[0].id, studentID: student)
  #expect(restored.previousAllDayEffort(for: row) == .rir)
  #expect(row.allDayEffortMode(previous: restored.previousAllDayEffort(for: row)) == .rir)
  let otherRow = try #require(
    AllDaySummaryTests.rows(AllDaySummaryTests.sets(1, weight: 100)).first)
  #expect(restored.previousAllDayEffort(for: otherRow) == nil)
  await restored.load(dayID: plan.days[0].id, studentID: otherStudent)
  #expect(restored.previousAllDayEffort(for: row) == nil)
  await restored.load(dayID: plan.days[0].id, studentID: student)
  #expect(restored.previousAllDayEffort(for: row) == .rir)
}

@MainActor
@Test func allDayTopSetDropTracksTheCheckedTopAndProtectsRecordedWeights() async throws {
  let original = StudentAddedTestPlan.unsettledDemo().days[0]
  let exercise = try #require(original.exercises.first?.exercise)
  let top = PrescribedSet(id: UUID(), setIndex: 0, reps: 3, rpe: 8)
  let drops: [Decimal] = [5, 7.5, 10]
  let backoffs = drops.enumerated().map { index, drop in
    PrescribedSet(
      id: UUID(), setIndex: index + 1, intensity: index == 0 ? .rpe(7) : nil,
      topSetDropKg: drop, loadMode: .freeWeight, reps: 5)
  }
  let slot = StudentPlanExercise(
    id: UUID(), exercise: exercise, sequenceIndex: 0, prescribedSets: [top] + backoffs)
  let day = StudentPlanDay(id: UUID(), date: original.date, exercises: [slot])
  let plan = StudentPlanView(cycleID: UUID(), weekIndex: 1, startDate: day.date, days: [day])
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(
      store: TestStudentPlanStore(seed: [StudentDemoSeed.studentID: plan])),
    logs: InMemoryStudentTrainingLogRepository())
  await model.load(dayID: day.id, studentID: StudentDemoSeed.studentID)
  func weights() -> [Decimal?] { model.currentDrafts?.dropFirst().map(\.actualWeight) ?? [] }
  #expect(weights() == [nil, nil, nil])
  model.updateWeight(rowIndex: 0, weight: 100)
  await model.cycleSetResult(id: top.id)
  #expect(weights() == [95, 92.5, 90])
  model.updateRPE(rowIndex: 2, rpe: 6)
  #expect(await model.saveAllDayRow(rowIndex: 2))
  model.updateWeight(rowIndex: 1, weight: 120)
  await model.cycleSetResult(id: backoffs[0].id)
  await model.load(dayID: day.id, studentID: StudentDemoSeed.studentID)
  #expect(weights() == [120, 92.5, 90])
  model.updateWeight(rowIndex: 0, weight: 105)
  #expect(await model.saveAllDayRow(rowIndex: 0))
  #expect(weights() == [120, 97.5, 95])
  #expect(model.currentDrafts?[2].topSetHint != nil)
  #expect(model.currentDrafts?[2].actualRPE == 6)
  await model.cycleSetResult(id: top.id)
  await model.cycleSetResult(id: top.id)
  #expect(weights() == [120, nil, nil])
}

@MainActor
@Test func referenceSetHintFollowsDisplayedWeekdayAcrossDays() async throws {
  let monday = try Date("2026-12-21T00:00:00Z", strategy: .iso8601)
  let tuesday = monday.addingTimeInterval(86_400)
  let wednesday = tuesday.addingTimeInterval(86_400)
  let slots = TrainingFlowDemoScenario.referenceSetExercises(date: monday)
  let source = StudentPlanDay(id: UUID(), dayOfWeek: 1, date: monday, exercises: [slots[0]])
  let target = StudentPlanDay(id: UUID(), dayOfWeek: 3, date: wednesday, exercises: [slots[1]])
  let plan = StudentPlanView(
    cycleID: UUID(), dateWindow: .init(from: monday, to: wednesday),
    weekIndex: 1, startDate: monday, days: [source, target])
  let student = StudentDemoSeed.studentID
  let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
  let model = TodayWorkoutViewModel(plans: plans, logs: InMemoryStudentTrainingLogRepository())
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let session = WeekDateSession(studentID: student, plans: plans, directory: directory)
  model.weekDates = session
  await model.load(dayID: target.id, studentID: student)
  let row = try #require(model.currentDrafts?.first)
  let original = try #require(model.referenceHint(for: row, unit: .kg))
  let mondayLabel = OnboardingLabels.label(TrainingDay.mon)
  #expect(original.contains("W1 " + mondayLabel))
  let moved = original.replacing(mondayLabel, with: OnboardingLabels.label(TrainingDay.tue))
  model.moveTrainingDay(source.id, to: tuesday)
  #expect(session.canUndo)
  #expect(model.referenceHint(for: row, unit: .kg) == moved)
  session.undo()
  #expect(model.referenceHint(for: row, unit: .kg) == original)
  model.applyPlanProjection(
    plan.updatingDates { $0.id == source.id ? source.moving(to: tuesday, coach: tuesday) : $0 })
  #expect(model.referenceHint(for: row, unit: .kg) == moved)
}

@MainActor
@Test func referenceSetChainTracksAutomaticWeightsOnly() async throws {
  let date = StudentAddedTestPlan.unsettledDemo().days[0].date
  let slots = TrainingFlowDemoScenario.referenceSetExercises(date: date)
  let day = StudentPlanDay(id: UUID(), date: date, exercises: slots)
  let plan = StudentPlanView(cycleID: UUID(), weekIndex: 1, startDate: date, days: [day])
  let student = StudentDemoSeed.studentID
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
    logs: InMemoryStudentTrainingLogRepository())
  await model.load(dayID: day.id, studentID: student)
  func weights() -> [Decimal?] { model.currentDrafts?.map(\.actualWeight) ?? [] }
  let first = slots[0].prescribedSets[0].id
  let second = slots[1].prescribedSets[0].id
  #expect(weights() == [190, nil, nil, nil])
  await model.cycleSetResult(id: first)
  #expect(weights() == [190, 172.5, nil, nil])
  let row = try #require(model.currentDrafts?[1])
  #expect(
    model.referenceHint(for: row, unit: .kg)?.contains("1×2 190 kg") == true
      || model.referenceHint(for: row, unit: .kg)?.contains("1×2 at 190 kg") == true)
  model.updateRPE(rowIndex: 1, rpe: 6)
  #expect(await model.saveAllDayRow(rowIndex: 1))
  await model.load(dayID: day.id, studentID: student)
  model.updateWeight(rowIndex: 0, weight: 200)
  #expect(weights() == [200, 182.5, nil, nil])
  #expect(await model.saveAllDayRow(rowIndex: 0))
  await model.cycleSetResult(id: first)
  #expect(weights() == [200, nil, nil, nil])
  await model.cycleSetResult(id: first)
  #expect(weights() == [200, nil, nil, nil])
  model.updateWeight(rowIndex: 0, weight: 190)
  await model.cycleSetResult(id: first)
  await model.cycleSetResult(id: second)
  #expect(weights() == [190, 172.5, 157.5, 157.5])
  let third = try #require(model.currentDrafts?[2])
  #expect(model.referenceHint(for: third, unit: .kg)?.contains("1×5") == true)
  model.updateWeight(rowIndex: 0, weight: 200)
  #expect(await model.saveAllDayRow(rowIndex: 0))
  #expect(weights() == [200, 172.5, 157.5, 157.5])
  model.updateWeight(rowIndex: 2, weight: 140)
  #expect(await model.saveAllDayRow(rowIndex: 2))
  await model.load(dayID: day.id, studentID: student)
  await model.cycleSetResult(id: second)
  #expect(weights() == [200, 172.5, 140, nil])
}

@MainActor
@Test func referenceSetLiftUsesFamilyHistoryOrRegisteredMaxWithoutReclassifying() async throws {
  let student = StudentDemoSeed.studentID
  let date = StudentAddedTestPlan.unsettledDemo().days[0].date
  let exercise = Exercise(
    id: UUID(), name: "变式", exerciseType: .mainLiftVariation, mainLiftFamily: .deadlift,
    isCompetitionLift: false, muscleGroups: [], equipment: [], createdAt: date)
  let slot = StudentPlanExercise(
    id: UUID(), exercise: exercise, sequenceIndex: 0,
    prescribedSets: [
      PrescribedSet(
        id: UUID(), setIndex: 0, intensity: .percentage(75), pctLift: .squat,
        percentageAnchor: .registeredOneRM, loadMode: .percentage, reps: 5),
      PrescribedSet(
        id: UUID(), setIndex: 1, intensity: .percentage(75), pctLift: .squat,
        percentageAnchor: .e1RM, loadMode: .percentage, reps: 5),
      PrescribedSet(
        id: UUID(), setIndex: 2, intensity: .percentage(75), pctLift: .bench,
        percentageAnchor: .e1RM, loadMode: .percentage, reps: 5),
    ])
  let day = StudentPlanDay(id: UUID(), date: date, exercises: [slot])
  let plan = StudentPlanView(cycleID: UUID(), weekIndex: 1, startDate: date, days: [day])
  let profile = OnboardingProfile(
    userId: student, squat1RMKg: 200, bench1RMKg: 100, createdAt: date, updatedAt: date)
  let point = E1RMHistoryPoint(
    id: UUID(), studentId: student, exerciseId: UUID(), family: .squat, setLogId: UUID(),
    computedAt: date, e1RMKg: 210, sourceWeightKg: 180, sourceReps: 4, sourceRPE: 8)
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
    logs: InMemoryStudentTrainingLogRepository(),
    e1rm: InMemoryE1RMRepository(seedPoints: [point]),
    onboarding: InMemoryOnboardingRepository(studentId: student, seed: profile))
  await model.load(dayID: day.id, studentID: student)
  let rows = try #require(model.currentDrafts)
  #expect(rows.map(\.actualWeight) == [150, 157.5, 75])
  #expect(rows.allSatisfy { $0.liftFamily == nil })
  #expect(model.weightSuggestion(forSetID: rows[1].id)?.weightKg == 157.5)
  #expect(
    model.referenceHint(for: rows[0], unit: .kg)
      == studentCopy(
        "按深蹲 1RM 200 kg 换算", traditional: "按深蹲 1RM 200 kg 換算",
        english: "From Squat 1RM at 200 kg"))
  #expect(model.referenceHint(for: rows[1], unit: .kg)?.contains("e1RM") == true)
  #expect(model.referenceHint(for: rows[2], unit: .lb)?.contains("220.5 lb") == true)
}

@MainActor
@Test func referenceSetSameRowUsesWireNumberAndOfflineDraft() async throws {
  let student = StudentDemoSeed.studentID
  let date = StudentAddedTestPlan.unsettledDemo().days[0].date
  let key = UUID()
  let exercise = Exercise(
    id: UUID(), name: "X", exerciseType: .accessory, isCompetitionLift: false,
    muscleGroups: [], equipment: [], createdByCoachID: UUID(), createdAt: date)
  let slot = StudentPlanExercise(
    id: UUID(), rowKey: key, exercise: exercise, sequenceIndex: 0,
    prescribedSets: [
      PrescribedSet(id: UUID(), setIndex: 0, setNumber: 4, weightKg: 101, reps: 3),
      PrescribedSet(
        id: UUID(), setIndex: 1, setNumber: 9, topSetDropKg: 7.5, refRowKey: key,
        refSetNumber: 4, loadMode: .freeWeight, reps: 5),
    ])
  let day = StudentPlanDay(id: UUID(), date: date, exercises: [slot])
  let plan = StudentPlanView(cycleID: UUID(), weekIndex: 1, startDate: date, days: [day])
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
    logs: InMemoryStudentTrainingLogRepository())
  await model.load(dayID: day.id, studentID: student)
  let rows = try #require(model.currentDrafts)
  #expect(
    model.referenceHint(for: rows[1], unit: .kg)
      == studentCopy(
        "先完成 第 4 组", traditional: "先完成 第 4 組", english: "Finish Set 4 first"))
  await model.cycleSetResult(id: rows[0].id)
  let drafts = try #require(model.currentDrafts)
  let data = try JSONEncoder().encode(drafts)
  let decoded = try JSONDecoder().decode([TodayWorkoutSetRowDraft].self, from: data)
  #expect(decoded == drafts)
  #expect(decoded[1].actualWeight == 93.5)
  #expect(
    TodayWorkoutViewModel.weightSuggestion(
      forSetID: rows[1].id, in: decoded, currentE1RMKg: nil)?.weightKg == 93.5)
}

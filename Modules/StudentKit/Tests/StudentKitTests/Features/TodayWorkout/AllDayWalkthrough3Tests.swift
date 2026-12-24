import CoreModels
import DesignSystem
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor
@Test func expandedExerciseShowsCountWithoutSummary() throws {
  let day = StudentAddedTestPlan.unsettledDemo().days[0]
  let drafts = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
  for node: AllDayExercise.Node in [.current, .pending, .completed] {
    let group = AllDayExercise(id: day.exercises[0].id, rows: drafts, node: node)
    let block = AllDayExerciseBlock(
      group: group, note: "", expanded: true, hidesName: false, viewModel: nil,
      editable: false, onExpand: {}, onVideo: { _ in }, onNote: { _ in }, onRemove: {})
    let inspected = try block.inspect()
    _ = try inspected.find(text: "0/\(group.rows.count)")
    #expect((try? inspected.find(viewWithAccessibilityIdentifier: "allDay.summary.reps.0")) == nil)
  }
}

@MainActor
@Test(arguments: [true, false])
func coachNoteShowsAllLines(expanded: Bool) throws {
  let day = StudentAddedTestPlan.unsettledDemo().days[0]
  let drafts = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
  let group = try #require(AllDayExercise.build(drafts: drafts, collapsed: []).first)
  let note = "第一行提醒\n第二行保持节奏\n第三行完整说明"
  let block = AllDayExerciseBlock(
    group: group, note: note, expanded: expanded, hidesName: false, viewModel: nil,
    editable: false, onExpand: {}, onVideo: { _ in }, onNote: { _ in }, onRemove: {})
  let inspected = try block.inspect()
  _ = try inspected.find(text: StudentStrings.localized(.exerciseCoach))
  let text = try inspected.find(viewWithAccessibilityIdentifier: "allDay.coachNote").text()
  #expect(try text.lineLimit() == nil)
  #expect(try text.string().contains("第三行完整说明"))
  #expect(try text.string() == note)
  #expect(
    StudentStrings.localized(.exerciseCoach)
      == studentCopy("教练", traditional: "教練", english: "Coach"))
}

@MainActor
@Test(arguments: [true, false])
func foldedCoachNoteOpensTheExerciseAndIsReadAloud(expanded: Bool) throws {
  let day = StudentAddedTestPlan.unsettledDemo().days[0]
  let drafts = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
  let group = try #require(AllDayExercise.build(drafts: drafts, collapsed: []).first)
  var taps = 0
  let block = AllDayExerciseBlock(
    group: group, note: "停稳再推", expanded: expanded, hidesName: true, viewModel: nil,
    editable: true, onExpand: { taps += 1 }, onVideo: { _ in }, onNote: { _ in }, onRemove: {})
  let header = try block.inspect().find(
    viewWithAccessibilityIdentifier: "allDay.expand.\(group.id)"
  ).button()
  let inHeader = try? header.labelView().find(
    viewWithAccessibilityIdentifier: "allDay.coachNote")
  #expect((inHeader != nil) == !expanded)
  #expect(try header.accessibilityValue().string().contains("停稳再推") == !expanded)
  try header.tap()
  #expect(taps == 1)
}

@MainActor
@Test func exerciseMessageUsesAnIconAndCenteredDialogCopy() throws {
  let day = StudentAddedTestPlan.unsettledDemo().days[0]
  let drafts = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
  let group = try #require(AllDayExercise.build(drafts: drafts, collapsed: []).first)
  var opened = false
  let block = AllDayExerciseBlock(
    group: group, note: "", expanded: true, hidesName: false, viewModel: nil,
    editable: true, onExpand: {}, onVideo: { _ in }, onNote: { _ in opened = true }, onRemove: {})
  let button = try block.inspect().find(viewWithAccessibilityIdentifier: "allDay.note.\(group.id)")
    .button()
  #expect(try button.labelView().findAll(ViewType.Text.self).isEmpty)
  try button.tap()
  #expect(opened)
  #expect(
    StudentStrings.localized(.allDayAskCoach)
      == studentCopy("给教练留言", traditional: "給教練留言", english: "Message your coach"))
  #expect(
    StudentStrings.localized(.allDayNotePlaceholder)
      == studentCopy(
        "这组感觉怎么样，或想问教练什么", traditional: "這組感覺怎麼樣，或想問教練什麼",
        english: "How did this set feel, or what would you like to ask your coach?"))
  let reference = ExerciseRefV1(
    exerciseName: "暂停卧推", dayDate: "2026-11-11", planDayID: day.id,
    planExerciseID: group.id, exerciseID: day.exercises[0].exercise.id)
  let dialog = ExerciseNoteSheet(reference: reference, send: { _ in true })
  _ = try dialog.inspect().find(
    text: studentCopy(
      "给教练留言 · 暂停卧推", traditional: "給教練留言 · 暂停卧推", english: "Message your coach · 暂停卧推"))
  #expect(try dialog.inspect().findAll(ViewType.NavigationStack.self).isEmpty)
  #expect(
    try dialog.inspect().find(button: StudentStrings.localized(.addedCancel)).labelView().text()
      .string() == studentCopy("取消", traditional: "取消", english: "Cancel"))
  #expect(try dialog.inspect().find(button: StudentStrings.localized(.allDaySend)).isDisabled())
}

@MainActor
@Test func percentagePrescriptionRemainsAtTheEndOfEachExpandedSet() throws {
  let day = StudentAddedTestPlan.unsettledDemo().days[0]
  var draft = try #require(TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []).first)
  draft.prescribed = PrescribedSet(
    id: draft.prescribed.id, setIndex: 0, intensity: .percentage(60),
    percentageAnchor: .topSet, loadMode: .percentage, reps: 5)
  draft.actualWeight = nil
  #expect(
    AllDayExerciseSummary.build(rows: [draft]).segments.first?.load
      == studentCopy("60% 顶组", traditional: "60% 頂組", english: "60% Top set"))
  for weight: Decimal? in [nil, 120] {
    draft.actualWeight = weight
    for editable in [true, false] {
      let row = AllDaySetRow(draft: draft, viewModel: nil, editable: editable, onVideo: {})
      let percentage = try row.inspect().find(text: "60%")
      #expect(try percentage.attributes().font() == .MeetPR.body(size: MeetPRFontMetrics.size11))
    }
  }
  #expect(AllDayExerciseSummary.build(rows: [draft]).segments.first?.load == "120")
}

@MainActor
@Test func allDayTopSetDropShowsPrescriptionAndCalculationBelowWeight() throws {
  let set = PrescribedSet(
    id: UUID(), setIndex: 1, intensity: .rpe(7), topSetDropKg: 10, loadMode: .freeWeight, reps: 5)
  var draft = AllDaySummaryTests.rows([set])[0]
  let pending = AllDaySetRow(draft: draft, viewModel: nil, editable: true, onVideo: {})
  _ = try pending.inspect().find(text: "RPE 7")
  _ = try pending.inspect().find(
    text: studentCopy("顶组 −10", traditional: "頂組 −10", english: "Top set −10"))
  _ = try pending.inspect().find(
    text: studentCopy("先完成顶组", traditional: "先完成頂組", english: "Finish the top set first"))
  _ = try AllDayWeightValue(draft: draft, unit: .lb).inspect().find(
    text: studentCopy("顶组 −22", traditional: "頂組 −22", english: "Top set −22"))
  draft.actualWeight = 190
  let ready = AllDaySetRow(draft: draft, viewModel: nil, editable: true, onVideo: {})
  _ = try ready.inspect().find(text: "190")
  _ = try ready.inspect().find(
    text: studentCopy("按顶组 200 kg 换算", traditional: "按頂組 200 kg 換算", english: "From top set 200 kg")
  )
}

@MainActor
@Test func referenceSetCrossWeekCopyAndPounds() async throws {
  let student = StudentDemoSeed.studentID
  let date = try Date("2026-12-21T00:00:00Z", strategy: .iso8601)
  let exercise = Exercise(
    id: UUID(), name: "A", exerciseType: .accessory, isCompetitionLift: false,
    muscleGroups: [], equipment: [], createdByCoachID: UUID(), createdAt: date)
  let key = UUID()
  let prior = StudentPlanExercise(
    id: UUID(), rowKey: key, exercise: exercise, sequenceIndex: 0,
    prescribedSets: [PrescribedSet(id: UUID(), setIndex: 0, reps: 2)])
  let slot = StudentPlanExercise(
    id: UUID(), rowKey: UUID(), exercise: exercise, sequenceIndex: 0,
    prescribedSets: [
      PrescribedSet(
        id: UUID(), setIndex: 0, topSetDropKg: 10, refRowKey: key, refSetNumber: 1,
        loadMode: .freeWeight, reps: 5),
      PrescribedSet(
        id: UUID(), setIndex: 1, intensity: .percentage(92), refRowKey: key,
        refSetNumber: 1, refActualKg: 190, percentageAnchor: .topSet, loadMode: .percentage,
        reps: 5),
      PrescribedSet(
        id: UUID(), setIndex: 2, intensity: .percentage(92), refRowKey: UUID(),
        refSetNumber: 1, percentageAnchor: .topSet, loadMode: .percentage, reps: 5),
    ])
  let week = StudentPlanDay(id: UUID(), date: date, exercises: [prior])
  let day = StudentPlanDay(id: UUID(), weekNumber: 2, date: date, exercises: [slot])
  let plan = StudentPlanView(cycleID: UUID(), weekIndex: 2, startDate: date, days: [week, day])
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
    logs: InMemoryStudentTrainingLogRepository())
  await model.load(dayID: day.id, studentID: student)
  let rows = try #require(model.currentDrafts)
  #expect(rows.map(\.actualWeight) == [nil, 172.5, nil])
  #expect(AllDayExerciseSummary.build(rows: rows).segments.map(\.load) == ["−10", "172.5", "92%"])
  #expect(AllDayExerciseSummary.build(rows: rows, unit: .lb).segments.first?.load == "−22")
  _ = try AllDayWeightValue(draft: rows[0], unit: .lb).inspect().find(text: "−22 lb")
  _ = try AllDayWeightValue(draft: rows[2], unit: .kg).inspect().find(text: "92%")
  let pending = AllDaySetRow(draft: rows[0], viewModel: model, editable: true, onVideo: {})
  _ = try pending.inspect().find(
    text: studentCopy("先完成 W1 周一 A", traditional: "先完成 W1 週一 A", english: "Finish W1 Mon A first"))
  let ready = AllDaySetRow(draft: rows[1], viewModel: model, editable: true, onVideo: {})
  _ = try ready.inspect().find(
    text: studentCopy(
      "按 W1 周一 A 190 kg 换算", traditional: "按 W1 週一 A 190 kg 換算",
      english: "From W1 Mon A at 190 kg"))
}

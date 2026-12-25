import CoreModels
import Foundation
import Networking
import Testing
import ViewInspector

@testable import StudentKit

private let sentence = "控制下降3秒，底部暂停1秒，站起"
private let hint = "节奏 3-1-0：控制下降3秒，底部暂停1秒，站起"
private let chinese = Locale(identifier: "zh-Hans")
private let english = Locale(identifier: "en")

private func tempoFixture(_ text: String? = sentence) -> ExerciseTempo? {
  ExerciseTempo(
    phases: [.init(seconds: 3), .init(seconds: 1), .init(seconds: 0)],
    label: "3-1-0", text: text)
}

private func projected(
  _ tempo: ExerciseTempo?, note: String?,
  fixture: (tree: TrainingPlanTree, catalogExercise: Exercise) = intensityProjectionFixture()
) -> StudentPlanView {
  let tree = fixture.tree
  let source = tree.exercises[0]
  let exercise = PlanExercise(
    id: source.id, planDayID: source.planDayID, exerciseID: source.exerciseID,
    isMainLift: true, sortOrder: 0, notes: note, tempo: tempo)
  return StudentPlanProjection.project(
    tree: TrainingPlanTree(
      plan: tree.plan, days: tree.days, exercises: [exercise], sets: tree.sets),
    catalog: [fixture.catalogExercise], weekIndex: 1)
}

@MainActor
@Test func tempoSurvivesProjectionLegacyCacheAndRefresh() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let student = UUID()
  let cache = StudentPlanCache(directory: directory)
  let fixture = intensityProjectionFixture()
  let old = projected(nil, note: hint + "\ncue", fixture: fixture)
  try await cache.save(plan: old, studentID: student)
  let current = directory.appending(path: "student-\(student)-plan-v3.json")
  #expect(try !String(contentsOf: current, encoding: .utf8).contains("\"tempo\""))
  let legacy = try #require(await cache.loadPlan(studentID: student))
  let legacyDay = try #require(legacy.days.first)
  let oldHeader = header(for: legacyDay)
  #expect(oldHeader.tempo == nil)
  #expect(oldHeader.note == hint + "\ncue")
  try await cache.save(plan: projected(nil, note: nil), studentID: student)
  let snapshot = await cache.loadPlan(id: old.cycleID, studentID: student)
  #expect(snapshot?.days == legacy.days)
  let fresh = projected(tempoFixture(), note: "cue", fixture: fixture)
  try await cache.save(plan: fresh, studentID: student)
  let updated = try #require(await cache.loadPlan(studentID: student))
  let day = try #require(updated.days.first)
  #expect(header(for: day).tempo == tempoFixture())
  #expect(header(for: day).note == "cue")
  #expect(day.exercises.first?.id == legacyDay.exercises.first?.id)
  let damaged = try String(contentsOf: current, encoding: .utf8)
    .replacing("\"seconds\":3", with: "\"seconds\":\"3\"")
  try Data(damaged.utf8).write(to: current)
  let recovered = try #require(await cache.loadPlan(studentID: student))
  #expect(recovered.days.first?.exercises.first?.tempo == nil)
  #expect(recovered.days.first?.exercises.first?.notes == "cue")
}

@MainActor
private func header(for day: StudentPlanDay) -> TodayWorkoutPresentation.Exercise {
  let drafts = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
  return TodayWorkoutPresentation(day: day, drafts: drafts, references: [:], started: true)
    .exercises[0]
}

@Test func tempoPresentationUsesServerSentenceAndLocalizedUnits() throws {
  let multi = try #require(TempoPresentation(tempoFixture(), locale: chinese))
  #expect(multi.badge == "3-1-0")
  #expect(multi.detail == sentence)
  #expect(multi.spoken == "节奏，" + sentence)
  let digits = try #require(TempoPresentation(tempoFixture(nil), locale: english))
  #expect(digits.badge == "3-1-0")
  #expect(digits.detail == nil)
  #expect(digits.spoken == "Tempo 3 1 0")
  #expect(TempoPresentation(nil) == nil)
  let pause = ExerciseTempo(phases: [.init(seconds: 2)], label: "2", text: "触胸暂停2秒")
  #expect(TempoPresentation(pause)?.badge == "触胸暂停2秒")
  #expect(TempoPresentation(pause)?.detail == nil)
  let single = ExerciseTempo(phases: [.init(seconds: 2)], label: "2")
  #expect(TempoPresentation(single, locale: chinese)?.badge == "2 秒")
  #expect(TempoPresentation(single, locale: english)?.badge == "2s")
  let zero = ExerciseTempo(phases: [.init(seconds: 0)], label: "0")
  #expect(TempoPresentation(zero, locale: chinese)?.badge == "0")
  #expect(TempoPresentation(zero, locale: english)?.badge == "0")
  let noPause = ExerciseTempo(phases: [.init(seconds: 0)], label: "0", text: "膝下不停")
  #expect(TempoPresentation(noPause)?.badge == "膝下不停")
  let long = "离地到膝盖3秒，膝下暂停1秒，快速锁定，控制下放2秒，落地停1秒"
  let five = ExerciseTempo(
    phases: [3, 1, 0, 2, 1].map { .init(seconds: $0) }, label: "3-1-0-2-1", text: long)
  let display = try #require(TempoPresentation(five))
  #expect(display.detail == long)
  #expect(display.clauses.map(\.text) == ["离地到膝盖3秒，", "膝下暂停1秒，", "快速锁定，", "控制下放2秒，", "落地停1秒"])
}

@MainActor
@Test(arguments: [true, false])
func tempoHistoryAppearsOnceInCalendarDayAndEntries(hasTempo: Bool) throws {
  let expected =
    studentCopy(
      hint, traditional: "節奏 3-1-0：" + sentence, english: "Tempo 3-1-0: " + sentence) + "\ncue"
  let day = projected(hasTempo ? tempoFixture() : nil, note: hasTempo ? "cue" : expected).days[0]
  let calendar = StudentCalendarData(days: [day], logs: [])
  #expect(calendar.sessions.values.first?.first?.moves.first?.note == expected)
  let detail = try DayDetailView(day: day, logs: []).inspect()
  let entries = try HistoryEntriesView(
    weeks: [.init(id: 1, days: [day])], logs: [], selectedExerciseName: .constant(nil)
  ).inspect()
  #expect(try detail.findAll(CoachNotePill.self).map { try $0.actualView().note } == [expected])
  #expect(try entries.findAll(CoachNotePill.self).map { try $0.actualView().note } == [expected])
}

@MainActor
@Test func tempoAppearsOnReadOnlySheetAndQuickLog() throws {
  let day = projected(tempoFixture(), note: "cue").days[0]
  let drafts = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
  let sheet = tempoSheet(day, drafts: drafts)
  #expect((try? sheet.inspect().find(text: "3-1-0")) != nil)
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [:])),
    logs: FailOnceTrainingLogRepository(failingAttempt: 1))
  for included in [true, false] {
    var plan = makeQuickLogTestPlan(drafts: drafts)
    plan.setExerciseIncluded(included, planExerciseID: day.exercises[0].id)
    let quick = QuickLogSheet(day: day, weekCode: "W1", plan: plan, viewModel: model) {}
    #expect((try? quick.inspect().find(text: "3-1-0")) != nil)
  }
}

@Test func tempoHistoryFormatsNotesInBothLanguages() {
  let single = ExerciseTempo(phases: [.init(seconds: 2)], label: "2")
  let zero = ExerciseTempo(phases: [.init(seconds: 0)], label: "0")
  let pause = ExerciseTempo(phases: [.init(seconds: 2)], label: "2", text: "底部暂停2秒")
  func verify(_ tempo: ExerciseTempo?, _ simplified: String, _ translated: String) {
    let exercise = projected(tempo, note: "cue").days[0].exercises[0]
    #expect(exercise.historyNote(locale: chinese) == simplified + "\ncue")
    #expect(exercise.historyNote(locale: english) == translated + "\ncue")
  }
  verify(tempoFixture(), hint, "Tempo 3-1-0: " + sentence)
  verify(tempoFixture(nil), "节奏 3-1-0", "Tempo 3-1-0")
  verify(single, "节奏 2 秒", "Tempo 2s")
  verify(zero, "节奏 0", "Tempo 0")
  verify(pause, "底部暂停2秒", "底部暂停2秒")
  for locale in [english, chinese] {
    let fixture = intensityProjectionFixture()
    let old = projected(nil, note: hint + "\ncue", fixture: fixture).days[0].exercises[0]
    #expect(old.historyNote(locale: locale) == hint + "\ncue")
    #expect(projected(nil, note: nil).days[0].exercises[0].historyNote(locale: locale) == nil)
  }
  let onlyTempo = projected(tempoFixture(), note: nil).days[0].exercises[0]
  #expect(onlyTempo.historyNote(locale: chinese) == hint)
  #expect(onlyTempo.historyNote(locale: Locale(identifier: "zh-Hant")) == "節奏 3-1-0：" + sentence)
}

@MainActor
@Test(arguments: [true, false])
func tempoHeaderReadsProgressThenTempoAndNote(expanded: Bool) throws {
  let day = projected(tempoFixture(), note: "cue").days[0]
  let drafts = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
  let group = try #require(AllDayExercise.build(drafts: drafts, collapsed: []).first)
  var taps = 0
  let block = AllDayExerciseBlock(
    group: group, note: "cue", tempo: header(for: day).tempo, expanded: expanded,
    hidesName: true, viewModel: nil, editable: true, onExpand: { taps += 1 },
    onVideo: { _ in }, onNote: { _ in }, onRemove: {})
  let button = try block.inspect().find(
    viewWithAccessibilityIdentifier: "allDay.expand.\(group.id)"
  ).button()
  _ = try button.labelView().find(text: "3-1-0")
  let name = try button.accessibilityLabel().string()
  #expect(name == drafts.first?.displayExerciseName)
  let value = try button.accessibilityValue().string()
  let spoken = try #require(TempoPresentation(tempoFixture())?.spoken)
  #expect(
    value.hasPrefix(StudentStrings.commaSeparated([TrainingSetProgress(drafts).spoken, spoken])))
  #expect(value.components(separatedBy: sentence).count == 2)
  #expect(value.hasSuffix("cue") == !expanded)
  try button.tap()
  #expect(taps == 1)
}

@Test func tempoDemoOnlyChangesTheOptInPage() {
  let base = StudentDemoSeed.makePlanView()
  let standard = TrainingFlowDemoScenario.trainingPage(base)
  #expect(standard.days[3].exercises.allSatisfy { $0.tempo == nil })
  let demo = TrainingFlowDemoScenario.trainingPage(base, showsTempo: true)
  let exercises = demo.days[3].exercises
  #expect(exercises.map { $0.tempo?.label } == ["3-1-0", "2", "5-0-0", "3-1-0-2-1"])
  #expect(exercises[0].notes != nil)
  #expect(exercises[1].tempo?.text == "触胸暂停2秒")
  #expect(exercises[2].tempo?.text == nil)
  #expect(exercises[3].tempo?.phases.count == 5)
}

@MainActor
@Test func tempoLongPauseKeepsSecondsTogetherAndSpeaksOriginalText() throws {
  let text = "杠铃下降到离胸口一厘米处停留10秒"
  let tempo = ExerciseTempo(phases: [.init(seconds: 10)], label: "10", text: text)
  let display = try #require(TempoPresentation(tempo, locale: chinese))
  let row = ExerciseTempoRow(tempo: display, highlighted: true)
  _ = try row.inspect().find(text: "杠铃下降到离胸口一厘米处停留10\u{2060}秒")
  #expect(display.spoken == "节奏，" + text)
}

private func tempoDay(_ tempos: [ExerciseTempo?]) -> StudentPlanDay {
  let squat = intensityProjectionFixture().catalogExercise
  let exercises = tempos.enumerated().map { index, tempo in
    StudentPlanExercise(
      id: UUID(), exercise: squat, sequenceIndex: index,
      prescribedSets: [
        PrescribedSet(id: UUID(), setIndex: 0, weightKg: 100, loadMode: .fixedWeight, reps: 5)
      ], tempo: tempo)
  }
  return StudentPlanDay(id: UUID(), date: .now, exercises: exercises)
}

@MainActor
private func tempoSheet(
  _ day: StudentPlanDay, drafts: [TodayWorkoutSetRowDraft]
) -> AllDaySheetView {
  AllDaySheetView(
    presentation: TodayWorkoutPresentation(
      day: day, drafts: drafts, references: [:], started: true),
    viewModel: nil, editable: false, today: day.date, onVideo: { _ in }, onNote: { _ in })
}

@MainActor
@Test func tempoDisappearsWhenOfflineDraftBecomesStudentAddedBeforePlanRefresh() throws {
  let day = tempoDay([tempoFixture()])
  var draft = try #require(TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []).first)
  draft.useAddedSlot(0, dayID: day.id)
  try #require(draft.planExerciseID == day.exercises[0].id)
  try #require(day.exercises[0].tempo != nil)
  let sheet = try tempoSheet(day, drafts: [draft]).inspect()
  let button = try sheet.find(
    viewWithAccessibilityIdentifier: "allDay.expand.\(draft.planExerciseID)"
  ).button()
  let name = try button.accessibilityLabel().string()
  #expect(name.contains(StudentStrings.localized(.addedAdded)))
  #expect(try button.labelView().findAll(ExerciseTempoRow.self).isEmpty)
  let value = try button.accessibilityValue().string()
  #expect(!value.contains(sentence))
}

@MainActor
@Test func tempoAndNoteStayHighlightedTogetherUntilExerciseAdvanceEnds() async throws {
  let student = StudentDemoSeed.studentID
  let plan = StudentAddedTestPlan.unsettledDemo()
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan])),
    logs: InMemoryStudentTrainingLogRepository())
  await model.load(dayID: plan.days[3].id, studentID: student)
  model.enterTrainingPage()
  let clock = SetSyncTestClock()
  model.exerciseAdvanceSleep = { _ in await clock.sleep() }
  let first = try #require(model.allDaySheet.first)
  func verify(expanded: Bool, highlighted: Bool) throws {
    let group = try #require(model.allDaySheet.first)
    let block = try AllDayExerciseBlock(
      group: group, note: "cue", tempo: tempoFixture(), expanded: expanded, hidesName: false,
      viewModel: model, editable: true, onExpand: {}, onVideo: { _ in }, onNote: { _ in },
      onRemove: {}
    ).inspect()
    #expect(try block.find(ExerciseCoachNote.self).actualView().highlighted == highlighted)
    #expect(try block.find(ExerciseTempoRow.self).actualView().highlighted == highlighted)
  }
  try verify(expanded: true, highlighted: true)
  for row in first.rows { await model.cycleSetResult(id: row.id) }
  try #require(model.finishingExerciseID == first.id)
  await clock.waitUntilSleeping()
  defer { clock.advance() }
  try verify(expanded: true, highlighted: true)
  try verify(expanded: false, highlighted: false)
  model.cancelExerciseAdvance()
  try verify(expanded: true, highlighted: false)
}

@Test func tempoHistoryMatchesSharedLegacyHints() throws {
  struct Sample: Decodable {
    let tempo: [ExerciseTempo.Phase]
    let tempoLabel: String
    let tempoText: String?
    let legacyHint: String
  }
  let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
  let url = root.appending(path: "specs/138-tempo-field/contract-samples.json")
  let samples = try MeetPRCodec.decoder.decode([Sample].self, from: Data(contentsOf: url))
  try #require(!samples.isEmpty)
  for sample in samples {
    let tempo = try #require(
      ExerciseTempo(phases: sample.tempo, label: sample.tempoLabel, text: sample.tempoText))
    let exercise = projected(tempo, note: nil).days[0].exercises[0]
    let locale = sample.legacyHint.hasPrefix("Tempo ") ? english : chinese
    #expect(exercise.historyNote(locale: locale) == sample.legacyHint)
  }
}

@Test func tempoEnglishClausesWrapWithoutIndentAndSpeakOriginalSentence() throws {
  let text = "Controlled descent 3s, Pause at the bottom 1s, Stand up"
  let display = try #require(TempoPresentation(tempoFixture(text), locale: english))
  #expect(
    display.clauses.map(\.text) == [
      "Controlled descent 3s,", "Pause at the bottom 1s,", "Stand up",
    ])
  #expect(display.clauses.map(\.spaceBefore) == [false, true, true])
  #expect(display.detail == text)
  #expect(display.spoken == "Tempo, " + text)
}

@MainActor
@Test func tempoRowsFollowEachSlotEvenWhenRepeatedNamesAreHidden() throws {
  let other = ExerciseTempo(phases: [.init(seconds: 5), .init(seconds: 0)], label: "5-0")
  let day = tempoDay([tempoFixture(), other, nil])
  let drafts = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
  let sheet = try tempoSheet(day, drafts: drafts).inspect()
  let blocks = sheet.findAll(AllDayExerciseBlock.self)
  #expect(try blocks.map { try $0.actualView().hidesName } == [false, true, true])
  let badges = try blocks.map { block in
    try block.findAll(ExerciseTempoRow.self).map { try $0.actualView().tempo.badge }
  }
  #expect(badges == [["3-1-0"], ["5-0"], []])
}

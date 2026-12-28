import CoreModels
import Foundation
import Networking
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor struct SelfTrainPagesTests {
  let file = URL.temporaryDirectory.appending(path: UUID().uuidString)

  private func make(_ seed: SelfLedger) -> SelfTrainStore {
    SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
  }

  @Test func homeShowsTotalAndUndoRestoresOnlyCreatedDay() async throws {
    let store = make(SelfDemo.regular.seed())
    defer {
      store.stop()
      try? FileManager.default.removeItem(at: file)
    }
    let home = try SelfHome(store: store).inspect()
    _ = try home.find(text: selfText("home.total"))
    _ = try home.find(text: selfText("home.daysAgo", ["n": "2"]))
    let derived = try #require(store.ledger.playDays.first)
    await store.deleteDay(derived)
    #expect(!store.undoable)
    await store.acceptSelection(derived.exerciseIds, request: .createDay, name: derived.name)
    await store.acceptSelection(derived.exerciseIds, request: .createDay, name: derived.name)
    let days = store.ledger.days
    #expect(days.count == 2)
    #expect(days.last?.name == String(derived.name.prefix(SelfStats.nameLimit() - 2)) + " 2")
    #expect(store.ledger.playDays.filter { $0.name == derived.name }.count == 1)
    await store.deleteDay(days[0])
    #expect(store.ledger.days.count == 1)
    await store.undo()
    #expect(store.ledger.days == days)
    #expect(!store.showWorkout)
  }

  @Test func calendarListHidesWarmupsButDayDetailKeepsThem() throws {
    let now = Date.now
    var seed = SelfDemo.new.seed()
    let exercise = try #require(seed.days.first?.exerciseIds.first)
    let warmup = SelfSet(weight: 40, reps: 8, warmup: true, completed: now)
    let working = SelfSet(weight: 120, reps: 5, completed: now)
    var workout = SelfWorkout(
      start: now, exercises: [SelfMove(id: exercise, sets: [warmup, working])])
    workout.finish(at: now)
    seed.save(workout)
    let store = make(seed)
    defer { store.stop() }
    let list = try SelfCalendarList(store: store, day: workout.day).inspect()
    let texts = list.findAll(ViewType.Text.self).compactMap { try? $0.string() }
    #expect(texts.contains("120 × 5"))
    #expect(!texts.contains("40 × 8"))
    #expect(!texts.contains(selfText("workout.warmupMark")))
    let detail = try SelfDayDetail(store: store, day: workout.day).inspect()
    _ = try detail.find(text: "40 kg × 8")
    _ = try detail.find(text: selfText("workout.warmupMark"))
  }

  @Test func detailUsesLastWorkoutAndPreservesOpenRows() async throws {
    let store = make(SelfDemo.new.seed())
    defer {
      store.stop()
      try? FileManager.default.removeItem(at: file)
    }
    for day in store.ledger.days {
      await store.play(day)
      let row = try #require(store.active?.sets.first)
      await store.update {
        $0.edit(row.id) { $0.reps = 0 }
        $0.check(row.id, at: .now, rest: 0)
        $0.exercises[0].sets.append(SelfSet())
      }
      #expect(await store.finish(all: true) == .ready(0))
      await store.reflect(try #require(store.rewardID), field: \.goal, value: "Pause")
    }
    let last = try #require(store.ledger.history.first)
    let page = try SelfDayDetail(store: store, day: last.day).inspect()
    _ = try page.find(text: selfText("history.multi", ["n": "2"]))
    _ = try page.find(text: selfText("history.resumeNamed", ["name": last.name]))
    #expect(page.findAll(SelfHistoryMove.self).count == 2)
    await store.reopen(last)
    #expect(store.active?.sets.count == 2)
    #expect(store.active?.sets.first?.failed == true)
    #expect(store.active?.reflection.goal == "Pause")
    #expect(store.ledger.history.count == 1)
  }
}

extension SelfTrainPagesTests {
  @Test func statsClipsWeeksAndOmitsMissingDurations() throws {
    let today = "2026-12-09"
    var ledger = SelfLedger()
    for day in ["2026-11-30", "2026-12-01", "2026-12-07", "2026-12-09"] {
      let start = SelfClock.date(day) + 43200
      let rows = [
        SelfSet(weight: 999, reps: 3, warmup: true, completed: start),
        SelfSet(weight: 100, reps: 2, completed: start),
        SelfSet(weight: 100, reps: 0, completed: start),
      ]
      var workout = SelfWorkout(start: start, exercises: [SelfMove(id: UUID(), sets: rows)])
      workout.finish(at: start + 600)
      workout.backfilled = day == today
      ledger.save(workout)
    }
    let store = make(ledger)
    defer { store.stop() }
    let month = SelfPeriod(ledger: store.ledger, selected: today, yearly: false, today: today)
    #expect(month.summary.count == 3)
    #expect(month.summary.volume == 600)
    #expect(month.summary.minutes == 10)
    #expect(month.rows.map(\.count) == [1, 2])
    let year = SelfPeriod(ledger: ledger, selected: today, yearly: true, today: today)
    #expect(year.rows.map(\.count) == [1, 3])
    let empty = SelfPeriod(ledger: ledger, selected: "2025-01-01", yearly: false, today: today)
    #expect(empty.summary.minutes == nil)
    _ = try SelfStatistics(store: store, selected: today).inspect().find(
      text: selfText("stats.weekly"))
  }

  @Test func trendUsesCalendarDistanceAndResetClearsTotal() async throws {
    let store = make(SelfDemo.new.seed())
    defer {
      store.stop()
      try? FileManager.default.removeItem(at: file)
    }
    let start = SelfClock.date("2026-09-01") + 43200
    for lift in LiftFamily.allCases { await store.record(lift, weight: 100, now: start) }
    await store.record(.bench, weight: 105, now: start + 86400)
    await store.record(.squat, weight: 120, now: start + 864000)
    let trend = SelfTrendData(ledger: store.ledger, kind: .record, today: "2026-09-21")
    let plot = trend.plot(nil)
    #expect(plot.points.map(\.value) == [300, 305, 325])
    #expect(plot.nearest(0.18)?.day == "2026-09-02")
    #expect(plot.nearest(0.8)?.value == 325)
    #expect(trend.value(.squat, on: "2026-09-02") == 100)
    await store.record(.squat, weight: nil)
    #expect(SelfTrendData(ledger: store.ledger, kind: .record).current(nil) == nil)
    _ = try SelfTrendPage(store: store, kind: .record).inspect().find(SelfPRFields.self)
    await store.stepRecord(.squat, by: 2.5)
    #expect(store.ledger.records(.squat).last?.value == 20)
    await store.stepRecord(.squat, by: -2.5)
    #expect(store.ledger.records(.squat).last?.value == 17.5)
  }

  @Test func estimateDetailAndBestExcludeWarmupAndFailures() throws {
    let store = make(SelfDemo.regular.seed())
    defer { store.stop() }
    let trend = SelfTrendData(ledger: store.ledger, kind: .e1rm)
    #expect(trend.current(nil) != nil)
    #expect(trend.best[.bench]?[5]?.value == 95)
    #expect(trend.best[.bench]?[10] == nil)
    _ = try SelfTrendPage(store: store, kind: .e1rm).inspect().find(text: selfText("trend.total"))
  }
}

extension SelfTrainPagesTests {
  @Test func glossaryAndHelpUseSharedRPEAndAllSeventeenTerms() async throws {
    let store = make(SelfDemo.new.seed())
    defer { store.stop() }
    await store.play(store.ledger.days[0])
    defer { try? FileManager.default.removeItem(at: file) }
    let workout = try #require(store.active)
    let move = try #require(workout.exercises.first)
    let row = try #require(move.sets.first)
    let cell = SelfCell(id: row.id, weight: true)
    let pad = SelfPad(
      store: store, move: move, row: row, cell: cell, selection: .constant(cell),
      input: .constant(nil))
    _ = try pad.inspect().find(SelfHelpButton.self)
    #expect(SelfHelp.rpe.content.title == EffortExplainer.content(for: .rpe).title)
    #expect(
      SelfHelp.rpe.content.rows.map(\.description)
        == EffortExplainer.content(for: .rpe).rows.map(\.description))
    for topic in SelfHelp.allCases {
      #expect(!topic.content.rows.isEmpty)
      _ = try SelfHelpSheet(topic: topic).inspect().find(text: selfText("help.allTerms"))
    }
    #expect(try SelfGlossary().inspect().findAll(SelfTerm.self).count == 17)
  }

  @Test func profileAndCSVIncludeOnlySelfRowsOnce() async throws {
    let store = make(SelfDemo.regular.seed())
    defer { store.stop() }
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [:]))
    let logs = InMemoryStudentTrainingLogRepository()
    let profile = SelfProfile(store: store, name: "Demo", plans: plans, logs: logs, logout: {})
    _ = try profile.inspect().find(text: selfText("profile.weeks"))
    _ = try profile.inspect().find(text: selfText("profile.terms"))
    let export = ExportDataViewModel(
      logs: logs, plans: plans, now: { Date(timeIntervalSince1970: 1_797_000_000) })
    defer { export.discardExport() }
    await export.export(studentID: store.student, additionalRows: store.ledger.csvRows())
    guard case .ready(let url) = export.state else {
      Issue.record("CSV unavailable")
      return
    }
    let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
    #expect(lines.first == Substring(TrainingLogCSVExporter.header))
    #expect(lines.count == 1 + store.ledger.workouts.values.flatMap(\.checked).count)
    #expect(
      lines.allSatisfy { $0.split(separator: ",", omittingEmptySubsequences: false).count == 10 })
  }
}

extension SelfTrainPagesTests {
  @Test func refreshKeepsDemoDaysAndManualRecords() async throws {
    let store = make(SelfDemo.new.seed())
    defer {
      store.stop()
      try? FileManager.default.removeItem(at: file)
    }
    let day = try #require(store.ledger.days.first)
    await store.deleteDay(day)
    await store.record(.bench, weight: 77.5)
    await store.flush()
    #expect(!store.pending)
    await store.refresh()
    #expect(!store.ledger.days.contains(day))
    #expect(store.ledger.records(.bench).last?.value == 77.5)
  }
}

extension SelfTrainPagesTests {
  @Test func emptyHomeStatsAndTrendsOfferNextSteps() throws {
    let store = make(SelfLedger())
    defer { store.stop() }
    let home = try SelfHome(store: store).inspect()
    _ = try home.find(text: selfText("home.noDays"))
    _ = try home.find(text: selfText("home.newDay"))
    _ = try SelfStatistics(store: store).inspect().find(text: selfText("history.start"))
    _ = try SelfTrendPage(store: store, kind: .record).inspect().find(
      text: selfText("trend.prTotalEmpty"))
    _ = try SelfTrendPage(store: store, kind: .e1rm).inspect().find(
      text: selfText("trend.e1rmTotalEmpty"))
  }

  @Test func oldEstimateRemainsInTrendAfterHomeWindowExpires() throws {
    var seed = SelfDemo.new.seed()
    let day = SelfClock.offset(SelfClock.day(.now), by: -35)
    let start = SelfClock.date(day) + 43200
    let moves = seed.catalog.keys.map {
      SelfMove(id: $0, sets: [SelfSet(weight: 100, reps: 3, completed: start)])
    }
    var workout = SelfWorkout(start: start, exercises: moves)
    workout.finish(at: start + 600)
    seed.save(workout)
    let store = make(seed)
    defer { store.stop() }
    let data = SelfTrendData(ledger: seed, kind: .e1rm)
    #expect(data.current(nil) == nil)
    #expect(data.plot(nil).points.count == 1)
    _ = try SelfTrendPage(store: store, kind: .e1rm).inspect().find(text: selfText("trend.e1rmOne"))
  }

  @Test func curveControlPointsStayBetweenAdjacentSamples() {
    let curve = SelfCurve(
      positions: [0, 0.01, 0.5, 0.6, 0.9, 1], values: [120, 130, 132, 112, 112, 180])
    var previous = CGPoint.zero
    var count = 0
    func visit(_ element: Path.Element) {
      switch element {
      case .move(let point): previous = point
      case .curve(let end, let left, let right):
        let range = min(previous.y, end.y)...max(previous.y, end.y)
        #expect(range.contains(left.y) && range.contains(right.y))
        previous = end
        count += 1
      default: break
      }
    }
    curve.path(in: CGRect(x: 0, y: 0, width: 320, height: 150)).forEach(visit)
    #expect(count == 5)
  }

  @Test func catalogFeedbackPrefillsOnlyForMissingExercise() throws {
    let form = try SelfFeedback(missingExercise: "Zercher").inspect()
    let category = try form.find(SelfFeedbackCategories.self).actualView().category
    #expect(category == .catalog)
    let message = try form.find(ViewType.TextEditor.self).input()
    #expect(message == selfText("feedback.missing", ["q": "Zercher"]))
    let blank = try SelfFeedback().inspect()
    #expect(try blank.find(ViewType.TextEditor.self).input().isEmpty)
    #expect(try blank.find(SelfFeedbackCategories.self).actualView().category == nil)
  }

  @Test func coachedPickerFeedbackStartsOnTheExerciseLibrary() throws {
    let hint = selfText("feedback.catalogHint")
    #expect(throws: Never.self) {
      try FeedbackFormView(prefill: "") {}.inspect().find(text: hint)
    }
    #expect(throws: (any Error).self) { try FeedbackFormView {}.inspect().find(text: hint) }
  }
}

extension SelfTrainPagesTests {
  @Test func feedbackRequiresExplicitCategoryBeforeSubmission() async {
    let draft = FeedbackViewModel()
    draft.category = nil
    draft.message = "Something is missing"
    #expect(!draft.canSubmit)
    await draft.submit { _ in Issue.record("Submitted without a category") }
    draft.category = .catalog
    #expect(draft.canSubmit)
  }
}

extension SelfTrainPagesTests {
  @Test func pickerProvidesLiveSuggestionsAndLibraryHeader() throws {
    let seed = SelfDemo.new.seed()
    let store = make(seed)
    defer { store.stop() }
    let create = try SelfExercisePicker(store: store, request: .createDay)
      .inspect().find(ExercisePicker.self).actualView()
    #expect(create.onSelectionChange != nil)
    #expect(create.header == nil)
    let browse = try SelfExercisePicker(store: store, request: .browse)
      .inspect().find(ExercisePicker.self).actualView()
    #expect(browse.header != nil)
    #expect(browse.editableTitle == nil)
  }
}

/// Only choosing or switching the mode may mention a coach.
extension SelfTrainPagesTests {
  @Test func copyMentionsACoachOnlyInTheModeSwitch() throws {
    var root = URL(filePath: #filePath)
    while !FileManager.default.fileExists(atPath: root.appending(path: "MeetPR.xcodeproj").path) {
      root.deleteLastPathComponent()
      try #require(root.path != "/")
    }
    let banned = #/教练|教練|[Cc]oach/#
    let file = "Modules/StudentKit/Sources/StudentKit/Resources/Localizable.xcstrings"
    let data = try Data(contentsOf: root.appending(path: file))
    let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let own = try #require(json["strings"] as? [String: Any]).filter {
      $0.key.hasPrefix("student.selfTrain.") && !$0.key.hasPrefix("student.selfTrain.mode.")
    }
    #expect(own.count > 200)
    for (key, entry) in own {
      let bytes = try JSONSerialization.data(withJSONObject: entry)
      let text = try #require(String(bytes: bytes, encoding: .utf8))
      #expect(text.firstMatch(of: banned) == nil, "\(key)")
    }
    // System prompts are shared by both modes.
    for language in ["zh-Hans", "zh-Hant", "en"] {
      let path = "MeetPR/Resources/\(language).lproj/InfoPlist.strings"
      let text = try String(contentsOf: root.appending(path: path), encoding: .utf8)
      #expect(text.firstMatch(of: banned) == nil, "\(language)")
    }
  }

  @Test func helpHidesCoachBindingAndUploadsWhileTrainingAlone() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let seed = SelfDemo.regular.seed()
    let store = SelfTrainStore(
      student: UUID(), file: folder, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
    defer { store.stop() }
    let everything = ["bind", "video", "phone", "data"]
    await store.choose(.independent)
    #expect(ComplianceHelpView.topics(for: store) == ["phone", "data"])
    await store.choose(.coached)
    #expect(ComplianceHelpView.topics(for: store) == everything)
    #expect(ComplianceHelpView.topics(for: nil) == everything)
  }
}

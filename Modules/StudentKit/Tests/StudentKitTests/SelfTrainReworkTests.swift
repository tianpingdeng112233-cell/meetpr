import CoreModels
import Foundation
import Networking
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor struct SelfTrainReworkTests {
  private let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
  private func makeStore(_ seed: SelfLedger = SelfDemo.new.seed()) -> SelfTrainStore {
    SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
  }

  @Test func undoKeepsReportReflection() async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let store = makeStore()
    defer { store.stop() }
    await store.start(
      SelfWorkout(start: .now, exercises: [SelfMove(id: UUID(), sets: [SelfSet(reps: 5)])]))
    #expect(await store.finish(all: true) == .ready(1))
    await store.reflect(try #require(store.rewardID), field: \.goal, value: "new")
    await store.undo()
    #expect(store.active?.reflection.goal == "new")
    #expect(store.active?.checked.isEmpty == true)
    let restored = makeStore()
    defer { restored.stop() }
    #expect(restored.active?.reflection.goal == "new")
  }
}

extension SelfTrainReworkTests {
  @Test func missingDraftDoesNotOverwriteIndependentFiles() async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let store = makeStore(SelfDemo.regular.seed())
    #expect(await store.commit { _ in })
    store.stop()
    let manager = FileManager.default
    try manager.removeItem(at: file.appending(path: "draft.json"))
    let paths = try manager.contentsOfDirectory(at: file, includingPropertiesForKeys: nil)
    let before = try paths.map { try Data(contentsOf: $0) }
    let restored = makeStore()
    defer { restored.stop() }
    #expect(restored.storageError)
    #expect(await !restored.commit { $0.available = true })
    #expect(try paths.map { try Data(contentsOf: $0) } == before)
  }
}

extension SelfTrainReworkTests {
  @Test(arguments: [true, false]) func failedInputCannotCheckOldReps(single: Bool) async throws {
    let manager = FileManager.default
    defer { try? manager.removeItem(at: file) }
    let store = makeStore()
    defer { store.stop() }
    let row = SelfSet(reps: single ? nil : 5, suggestedReps: true)
    let move = SelfMove(id: UUID(), sets: [row])
    await store.start(SelfWorkout(start: .now, exercises: [move]))
    let draft = file.appending(path: "draft.json")
    let saved = file.appending(path: "saved")
    try manager.moveItem(at: draft, to: saved)
    try manager.createDirectory(at: draft, withIntermediateDirectories: false)
    await store.update { $0.input("7", cell: SelfCell(id: row.id, weight: false)) }
    #expect(store.storageError)
    try manager.removeItem(at: draft)
    try manager.moveItem(at: saved, to: draft)
    if single { #expect(await store.tick(row, move: move) == nil) }
    #expect(await store.finish(all: true) == .ready(single ? 0 : 1))
    #expect(store.ledger.history.first?.checked.first?.reps == 7)
  }
}

extension SelfTrainReworkTests {
  @Test func unreadableQueueRequiresDeletionWarningAndCancelInvalidatesSubmit() async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let store = makeStore()
    await store.play(store.ledger.days[0])
    store.stop()
    try Data("bad".utf8).write(to: file.appending(path: "draft.json"))
    let next = makeStore()
    defer { next.stop() }
    let account = InMemoryAccountRepository()
    let model = DeleteAccountViewModel(account: account, selfTrain: next) {}
    model.confirmationText = DeleteAccountViewModel.requiredWord
    await model.submit()
    #expect(model.showsPendingWarning)
    #expect(!model.canSubmit)
    let cancelled = try #require(model.warningID)
    await model.uploadBeforeDeletion(for: cancelled)
    #expect(model.showsPendingWarning)
    model.cancelPendingWarning()
    await model.confirmDeletion(cancelled)?.value
    #expect(await !account.deleted)
  }
}

extension SelfTrainReworkTests {
  private func change(open: Bool, revision: Int) throws -> SelfChangeDTO {
    let bytes = try SelfTrainContractTests().sample("morning")
    var data = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    data["revision"] = revision
    data["workout_date"] = SelfClock.day(.now)
    if open {
      data["finished_at"] = NSNull()
      data["ended_at"] = NSNull()
    }
    return try MeetPRCodec.decoder.decode(
      SelfChangeDTO.self, from: JSONSerialization.data(withJSONObject: data))
  }

  @Test func idleDeviceOnlyFollowsRemoteUntilExplicitResume() async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let store = makeStore()
    defer { store.stop() }
    let draft = try change(open: true, revision: 6)
    await store.commit { $0.merge(draft) }
    await store.closeIfNeeded(at: .now + 86400)
    let history = try #require(store.ledger.history.first)
    #expect(history.finished == nil)
    #expect(history.checked.count == 3)
    #expect(store.active == nil)
    #expect(!store.pending)
    let finished = try change(open: false, revision: 7)
    await store.commit { $0.merge(finished) }
    #expect(store.ledger.history.first?.finished == finished.workout?.finishedAt)
    let resumed = try change(open: true, revision: 8)
    await store.commit { $0.merge(resumed) }
    await store.reopen(try #require(store.ledger.history.first))
    #expect(store.active?.id == draft.id)
    await store.discard()
    #expect(store.active == nil)
    #expect(store.ledger.history.first?.id == draft.id)
    #expect(store.ledger.workout(draft.id)?.payload.finishedAt == nil)
  }

  @Test func serverPauseAndGapOnlyCountUntilLastTick() throws {
    let remote = try change(open: false, revision: 7)
    let restored = try #require(SelfWorkout(remote))
    let tick = try #require(restored.lastTick)
    for automatic in [false, true] {
      var workout = restored
      workout.ended = tick
      workout.reopen(at: tick + 7200)
      workout.finish(at: tick + 7300, automatic: automatic)
      #expect(workout.minutes == 29)
      #expect(workout.payload.pausedSeconds == 60)
    }
  }
}

extension SelfTrainReworkTests {
  @Test func cancelledWarningCannotConfirmNextAttempt() async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let store = makeStore()
    defer { store.stop() }
    await store.play(store.ledger.days[0])
    let account = InMemoryAccountRepository()
    let model = DeleteAccountViewModel(account: account, selfTrain: store) {}
    model.confirmationText = DeleteAccountViewModel.requiredWord
    model.beginSubmission()
    let first = try #require(model.warningID)
    #expect(!model.canSubmit)
    model.cancelPendingWarning()
    model.beginSubmission()
    await model.uploadBeforeDeletion(for: first)
    #expect(store.pending)
    await model.confirmDeletion(first)?.value
    #expect(model.showsPendingWarning)
    #expect(await !account.deleted)
    let current = try #require(model.warningID)
    let request = model.confirmDeletion(current)
    #expect(!model.canSubmit)
    await request?.value
    #expect(await account.deleted)
  }

  @Test func confirmationCountsOpenWorkingSetsAndSkipsRemainingWarmups() {
    let now = Date.now
    let warm = SelfSet(weight: 60, reps: 8, warmup: true)
    let filled = SelfSet(reps: 3, completed: now)
    let pending = SelfSet(reps: 2)
    var workout = SelfWorkout(
      start: now, exercises: [SelfMove(id: UUID(), sets: [warm, filled, pending, SelfSet()])])
    #expect(workout.complete(at: now, all: false) == .confirm(2))
    workout.exercises[0].sets = [warm, filled]
    var skip = workout
    #expect(workout.complete(at: now, all: false) == .ready(0))
    #expect(workout.checked == [filled])
    #expect(skip.complete(at: now, all: true) == .ready(0))
    #expect(skip.sets == [filled])
  }
}

extension SelfTrainReworkTests {
  @Test func eventTimeClampsBothEdgesAndUsesCoachLogTime() {
    let date = SelfClock.date("2026-12-26")
    var workout = SelfWorkout(start: date + 28800, exercises: [])
    let early = SelfSet(completed: date + 3600)
    let late = SelfSet(completed: date + 110000)
    let inside = SelfSet(completed: date + 90000)
    #expect(workout.recordTime(early) == date + 14400)
    #expect(workout.recordTime(late) == date + 100800 - 0.001)
    workout.coached = true
    #expect(workout.recordTime(inside) == date + 90000)
    workout.coached = false
    workout.backfilled = true
    #expect(workout.recordTime(late) == date + 100800 - 0.001)
  }

  @Test func checkedActiveSetSeparatesManualEdits() async {
    defer { try? FileManager.default.removeItem(at: file) }
    let store = makeStore()
    defer { store.stop() }
    let date = SelfClock.date("2026-12-26")
    await store.record(.squat, weight: 140, now: date + 25200)
    let row = SelfSet(weight: 150, reps: 1, completed: date + 28800)
    let move = SelfMove(id: store.ledger.days[0].exerciseIds[0], sets: [row])
    await store.start(SelfWorkout(start: date + 28500, exercises: [move]))
    await store.record(.squat, weight: 90, now: date + 32400)
    await store.record(.squat, weight: 95, now: date + 32500)
    #expect(store.ledger.entries.map(\.weightKg) == [140, 95])
  }

  @Test func derivedDaysKeepLatestAndPlayOldestFirst() throws {
    let seed = SelfDemo.regular.seed(today: "2026-12-27")
    let days = seed.playDays
    #expect(days.map { seed.workouts[$0.id]?.day } == ["2026-12-21", "2026-12-23", "2026-12-25"])
    let day = try #require(days.first)
    #expect(seed.workout(day: day, now: .now).name == day.name)
    var workout = SelfWorkout(start: .now, exercises: [])
    workout.name = "Squat & Bench Day"
    #expect(workout.payload.name == "Squat & Bench Day")
  }
}

extension SelfTrainReworkTests {
  @Test func todayRecalculatesRollingPeakWithoutInventingExpiredValue() {
    var seed = SelfDemo.new.seed()
    for (day, weight) in [("2026-12-01", 150.0), ("2026-12-24", 140.0)] {
      let start = SelfClock.date(day) + 43200
      let row = SelfSet(weight: weight, reps: 1, rpe: 10, completed: start)
      let move = SelfMove(id: seed.days[0].exerciseIds[0], sets: [row])
      var workout = SelfWorkout(start: start, exercises: [move])
      workout.finish(at: start)
      seed.save(workout)
    }
    let plot = SelfTrendData(ledger: seed, kind: .e1rm, today: "2026-12-29").plot(.squat)
    #expect(plot.points.map(\.day) == ["2026-12-01", "2026-12-24", "2026-12-29"])
    #expect(plot.points.last?.value == 140)
    let expired = SelfTrendData(ledger: seed, kind: .e1rm, today: "2027-01-21")
    #expect(expired.plot(.squat).points.last?.day == "2026-12-24")
  }

  @Test func curveSamplesFourteenBinsButKeepsEveryDragTarget() {
    let rows = (0...140).map {
      SelfPoint(day: SelfClock.offset("2026-01-01", by: $0), value: Double($0))
    }
    let plot = SelfPlot(rows, today: "2026-05-21")
    let curve = SelfCurve(positions: plot.positions, values: rows.map(\.value))
    var ends: [CGFloat] = []
    func capture(_ element: Path.Element) {
      if case .curve(let end, _, _) = element { ends.append(end.x.rounded()) }
    }
    let rect = CGRect(x: 0, y: 0, width: 140, height: 100)
    curve.path(in: rect).forEach(capture)
    #expect(curve.point(7, in: rect).x.rounded() == 7)
    #expect(ends.count == 15)
    #expect(ends.first == 9)
    #expect(ends.last == 140)
    #expect(plot.nearest(0.05)?.value == 7)
  }

  @Test func nameLimitsRespectUILanguageAndSuffix() async {
    #expect(SelfStats.nameLimit(.english) == 24)
    #expect(SelfStats.nameLimit(.simplifiedChinese) == 12)
    #expect(SelfStats.nameLimit(.traditionalChinese) == 12)
    defer { try? FileManager.default.removeItem(at: file) }
    let store = makeStore()
    defer { store.stop() }
    for _ in 0..<2 {
      await store.acceptSelection(
        store.ledger.days[0].exerciseIds, request: .createDay,
        name: "ABCDEFGHIJKLMNOPQRSTUVWXYZ")
    }
    #expect(store.ledger.days.last?.name.count == SelfStats.nameLimit())
    #expect(store.ledger.days.last?.name.hasSuffix(" 2") == true)
  }
}

extension SelfTrainReworkTests {
  @Test func pausedRelaunchFreezesBothClocksAndUncheckPrecedesFinish() async throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let store = makeStore()
    let start = Date.now - 600
    let row = SelfSet(reps: 5)
    let move = SelfMove(id: UUID(), sets: [row])
    await store.start(SelfWorkout(start: start, exercises: [move]))
    await store.update {
      $0.check(row.id, at: start + 60, rest: 180)
      $0.pause(at: start + 90)
    }
    store.stop()
    let next = makeStore()
    defer { next.stop() }
    #expect(next.active?.elapsed(at: .now) == 90)
    #expect(next.restState == nil)
    await next.returnToWorkout()
    let remaining = try #require(next.active?.rest?.end.timeIntervalSinceNow)
    #expect((148...150).contains(remaining))
    _ = await next.tick(row, move: move)
    #expect(await next.finish(all: false) == .confirm(1))
    #expect(next.active?.rest == nil)
  }

  @Test func compactStatsAndPadCopy() throws {
    let span = SelfPeriod.dayRange("2026-12-01", "2026-12-06", language: .simplifiedChinese)
    #expect(span == "1–6日")
    #expect(selfText("stats.sessions", language: .simplifiedChinese) == "次数")
    let row = SelfSet(reps: 5, rpe: 8, completed: .now)
    #expect(SelfStats([row]).averageText == "8.0")
    let store = makeStore()
    defer { store.stop() }
    let move = SelfMove(id: store.ledger.days[0].exerciseIds[0], sets: [row])
    let number = selfText("workout.setN", ["n": "1"])
    for effort in [nil, 8.0] {
      var current = row
      current.rpe = effort
      let pad = SelfPad(
        store: store, move: move, row: current,
        cell: SelfCell(id: row.id, weight: true), selection: .constant(nil), input: .constant(nil))
      let caption = effort == nil ? store.ledger.label(move.id) + " · " + number : number
      _ = try pad.inspect().find(text: caption)
    }
  }
}

extension SelfTrainReworkTests {
  @Test func emptyBodyweightSetFocusesReps() async {
    defer { try? FileManager.default.removeItem(at: file) }
    let store = makeStore()
    defer { store.stop() }
    let row = SelfSet()
    let move = SelfMove(id: UUID(), sets: [row])
    await store.start(SelfWorkout(start: .now, exercises: [move]))
    #expect(await store.tick(row, move: move) == SelfCell(id: row.id, weight: false))
  }
}

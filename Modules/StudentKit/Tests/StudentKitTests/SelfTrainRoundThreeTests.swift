import CoreModels
import Foundation
import Networking
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor struct SelfTrainRoundThreeTests {
  @Test(arguments: [false, true])
  func newerCompletionRetainsOnlyUncheckedLocalDraft(pending: Bool) throws {
    let now = Date.now
    let squat = UUID()
    let bench = SelfMove(id: UUID(), note: "pause")
    let draft = SelfSet(reps: 7)
    var local = SelfWorkout(
      start: now,
      exercises: [
        SelfMove(id: squat, sets: [SelfSet(reps: 3, completed: now), draft], note: "old"), bench,
      ])
    local.finish(at: now)
    var ledger = SelfLedger()
    ledger.workouts[local.id] = local
    var remote = local
    remote.revision = 2
    remote.exercises[0].note = ""
    remote.exercises[0].sets = [SelfSet(reps: 8, completed: now)]
    let data = try MeetPRCodec.encoder.encode(remote.payload)
    var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    json["id"] = local.id.uuidString
    let change = try MeetPRCodec.decoder.decode(
      SelfChangeDTO.self, from: JSONSerialization.data(withJSONObject: json))
    if pending { ledger.dirty[local.id] = 1 }
    ledger.merge(change)
    if pending {
      let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: file) }
      let disk = SelfStorage(directory: file)
      try disk.write(&ledger, replacing: nil)
      ledger = try #require(try disk.load())
      #expect(ledger.workout(local.id)?.checked.first?.reps == 3)
      ledger.acknowledge(local.id, revision: 1)
    }
    var merged = try #require(ledger.workout(local.id))
    #expect(merged.sets.map(\.reps) == [8])
    merged.reopen(at: now)
    #expect(merged.checked.map(\.reps) == [8])
    #expect(merged.exercises.first?.note == "")
    #expect(merged.sets.contains(draft))
    #expect(merged.exercises.last == bench)
  }
}

extension SelfTrainRoundThreeTests {
  @Test func foregroundDoesNotCloseAgainAfterPull() async throws {
    let start = SelfClock.date("2026-12-27") + 1200
    let row = SelfSet(reps: 5, completed: start + 9600)
    var seed = SelfLedger()
    seed.mode = .independent
    seed.active = SelfWorkout(start: start, exercises: [SelfMove(id: UUID(), sets: [row])])
    let started = AsyncStream.makeStream(of: Void.self)
    let resume = AsyncStream.makeStream(of: Void.self)
    let profile = try MeetPRCodec.encoder.encode(
      SelfProfileDTO(
        trainingMode: .independent, needsChoice: false, days: [], prEntries: [], exercises: []))
    let api = APIClient { request in
      switch request.url?.lastPathComponent {
      case "state": return APIResponse(data: profile, statusCode: 200)
      case "workouts":
        started.continuation.yield(())
        for await _ in resume.stream { break }
        let page = #"{"workouts":[],"has_more":false,"next":42}"#
        return APIResponse(data: Data(page.utf8), statusCode: 200)
      default: return APIResponse(data: Data(), statusCode: 204)
      }
    }
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let store = SelfTrainStore(student: UUID(), file: file, api: api, seed: seed, token: { "test" })
    defer { store.stop() }
    let now = start + 16800
    async let refresh: Void = store.refresh(foreground: true, now: now)
    for await _ in started.stream { break }
    await store.update {
      $0.check(row.id, at: now, rest: 0)
      $0.edit(row.id) { $0.reps = 7 }
    }
    resume.continuation.finish()
    await refresh
    #expect(store.ledger.cursor == 42)
    #expect(store.active?.sets.first?.reps == 7)
  }
}

extension SelfTrainRoundThreeTests {
  @Test func acknowledgementAppliesNewerDeletionAlreadyPastCursor() async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    var seed = SelfLedger()
    let now = Date.now
    let move = SelfMove(id: UUID(), sets: [SelfSet(reps: 3, completed: now)])
    var workout = SelfWorkout(start: now, exercises: [move])
    workout.revision = 4
    workout.finish(at: now)
    seed.save(workout)
    let id = workout.id
    let started = AsyncStream.makeStream(of: Void.self)
    let resume = AsyncStream.makeStream(of: Void.self)
    let api = APIClient { request in
      if request.httpMethod == "PUT" {
        started.continuation.yield(())
        for await _ in resume.stream { break }
      }
      if request.url?.lastPathComponent == "workouts" {
        let page = """
          {"workouts":[{"id":"\(id)","revision":6,"deleted":true}],"next":6,"has_more":false}
          """
        return APIResponse(data: Data(page.utf8), statusCode: 200)
      }
      return APIResponse(data: Data(), statusCode: 204)
    }
    let store = SelfTrainStore(student: UUID(), file: file, api: api, seed: seed, token: { "test" })
    defer { store.stop() }
    async let send: Void = store.flush()
    for await _ in started.stream { break }
    await store.pullHistory()
    #expect(store.ledger.workout(id)?.revision == 5)
    #expect(store.ledger.cursor == 6)
    resume.continuation.finish()
    await send
    #expect(!store.pending)
    #expect(store.ledger.workout(id) == nil)
    #expect(try SelfStorage(directory: file).load()?.deletions[id] == 6)
  }
}

extension SelfTrainRoundThreeTests {
  @Test func quickExtendThenEndCannotRestartFromIntermediateSave() async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    var seed = SelfLedger()
    seed.mode = .independent
    let now = Date.now
    let row = SelfSet(reps: 5)
    var workout = SelfWorkout(start: now, exercises: [SelfMove(id: UUID(), sets: [row])])
    workout.check(row.id, at: now, rest: 60)
    seed.active = workout
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
    defer { store.stop() }
    store.syncRing()
    let trigger = store.ringTrigger
    store.ring.adjust(by: 15)
    let extended = try #require(store.ring.model.endsAt)
    store.ring.end()
    await store.persistRing(extended, for: trigger)
    store.syncRing()
    #expect(store.ring.model.phase == .idle)
    await store.persistRing(nil, for: trigger)
    #expect(try SelfStorage(directory: file).load()?.active?.rest == nil)
  }
}

extension SelfTrainRoundThreeTests {
  @Test func oneRealPerformanceStillNeedsAnotherForCurve() throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let today = SelfClock.day(.now)
    let yesterday = SelfClock.offset(today, by: -1)
    let time = SelfClock.date(yesterday) + 36000
    var seed = SelfDemo.new.seed()
    let moves = seed.days.flatMap(\.exerciseIds).map {
      SelfMove(id: $0, sets: [SelfSet(weight: 100, reps: 1, completed: time)])
    }
    var workout = SelfWorkout(start: time, exercises: moves)
    workout.finish(at: time)
    seed.save(workout)
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
    defer { store.stop() }
    let trend = SelfTrendData(ledger: store.ledger, kind: .e1rm, today: today)
    #expect(trend.series(nil).map(\.day) == [yesterday, today])
    _ = try SelfTrendPage(store: store, kind: .e1rm).inspect().find(text: selfText("trend.e1rmOne"))
  }
}

extension SelfTrainRoundThreeTests {
  @Test func liveCardFollowsExpandedMoveAcrossReentry() async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.new.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
    defer { store.stop() }
    let day = seed.days[0]
    let bench = day.exerciseIds[1]
    await store.play(day)
    await store.update {
      $0.exercises[0].sets[0].warmup = true
      $0.expand(bench)
    }
    store.showWorkout = false
    let workout = try #require(store.active)
    let label = seed.label(bench) + " · " + workout.progressLabel
    _ = try SelfLiveCard(store: store, workout: workout).inspect().find(text: label)
    await store.returnToWorkout()
    #expect(store.active?.exercises.first { !$0.collapsed }?.id == bench)
  }
}

extension SelfTrainRoundThreeTests {
  @Test func completeAllChecksWarmupsButOnlyAnnouncesWorkingSets() async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.new.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
    defer { store.stop() }
    let move = SelfMove(id: UUID(), sets: [SelfSet(reps: 8, warmup: true), SelfSet(reps: 3)])
    await store.start(SelfWorkout(start: .now, exercises: [move]))
    #expect(await store.finish(all: false) == .confirm(1))
    #expect(await store.finish(all: true) == .ready(1))
    #expect(store.toast == selfText("workout.filled", ["n": "1"]))
    #expect(store.ledger.history.first?.checked.map(\.warmup) == [true, false])
    await store.undo()
    #expect(store.active?.checked.isEmpty == true)
    await store.update { $0.exercises[0].sets[1] = SelfSet() }
    #expect(await store.finish(all: true) == .ready(0))
    #expect(store.undoable)
  }
}

extension SelfTrainRoundThreeTests {
  @Test func weekStripShowsOneWordOrFourCharactersOnOneLine() throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    var seed = SelfDemo.new.seed()
    let now = Date.now
    let move = SelfMove(id: UUID(), sets: [SelfSet(reps: 3, completed: now)])
    var workout = SelfWorkout(start: now, exercises: [move])
    workout.name = "Deadlift Day"
    workout.finish(at: now)
    seed.save(workout)
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
    defer { store.stop() }
    var day = try SelfHome(store: store).inspect().find(SelfWeekCell.self) {
      try $0.actualView().today
    }.actualView()
    day.language = .english
    let cell = try day.inspect().find(text: "Deadlift")
    #expect(try cell.lineLimit() == 1)
    #expect(try cell.truncationMode() == .tail)
    let chinese = SelfWeekCell(
      day: workout.day, today: true, name: "深蹲卧推日", language: .simplifiedChinese)
    _ = try chinese.inspect().find(text: "深蹲卧推")
  }
}

extension SelfTrainRoundThreeTests {
  @Test func trainingReservesAnotherRingBelowAddExercise() throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.new.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
    defer { store.stop() }
    let workout = seed.workout(day: seed.days[0], now: .now)
    let training = SelfTraining(store: store, workout: workout)
    let scroll = try training.inspect().find(ViewType.ScrollView.self)
    let heights = scroll.findAll(ViewType.Color.self).compactMap { try? $0.fixedHeight() }
    #expect(heights.contains { $0 >= 100 + RestRingMetrics.diameter })
  }
}

extension SelfTrainRoundThreeTests {
  @Test(arguments: [SelfPickerRequest.start, .browse])
  func pickerFitsLargestTextAboveKeyboard(_ request: SelfPickerRequest) throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.new.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
    defer { store.stop() }
    let picker = SelfExercisePicker(store: store, request: request)
      .dynamicTypeSize(.accessibility5)
    let renderer = ImageRenderer(content: picker)
    renderer.proposedSize = ProposedViewSize(width: 360, height: 240)
    let image = try #require(renderer.cgImage)
    #expect(image.width <= 360)
    #expect(image.height <= 240)
  }
}

extension SelfTrainRoundThreeTests {
  @Test func coachIsLazyThenRetainedAndInertUntilRoutedBack() async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.regular.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
    defer { store.stop() }
    var opened = false
    let layer = SelfCoachLayer(
      store: store, opened: Binding(get: { opened }, set: { opened = $0 })
    ) { Text("Coach draft") }
    #expect(try layer.inspect().findAll(ViewType.Text.self).isEmpty)
    await store.goToCoach()
    let visible = try layer.inspect().find(text: "Coach draft")
    try visible.callOnAppear()
    #expect(opened)
    await store.choose(.independent)
    let hidden = try layer.inspect().find(text: "Coach draft")
    #expect(!hidden.allowsHitTesting())
    #expect(hidden.isDisabled())
    #expect(try hidden.accessibilityHidden())
    #expect(try hidden.opacity() == 0)
    let navigation = PendingUploadFailure()
    navigation.receive(UploadFailureDestination(setLogID: UUID(), trainingDate: .now))
    await store.routeUploadFailure(navigation)
    let returned = try layer.inspect().find(text: "Coach draft")
    #expect(returned.allowsHitTesting())
    #expect(!returned.isDisabled())
    #expect(try returned.opacity() == 1)
    #expect(navigation.consume(for: store.student) != nil)
  }
}

extension SelfTrainRoundThreeTests {
  @Test(arguments: [true, false])
  func mergedDraftNeverUploadsMoreThanAllowed(tooManyMoves: Bool) async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.new.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
    defer { store.stop() }
    let now = Date.now
    let draft = SelfSet(reps: 3)
    let checked = (0..<50).map { _ in SelfSet(reps: 5, completed: now) }
    let move = SelfMove(id: UUID(), sets: tooManyMoves ? [draft] : checked + [draft])
    let others = (0..<30).map { _ in SelfMove(id: UUID(), sets: [SelfSet(reps: 3, completed: now)])
    }
    let moves = tooManyMoves ? others + [move] : [move]
    await store.start(SelfWorkout(start: now, exercises: moves))
    _ = await store.tick(draft, move: move)
    #expect(store.active?.sets.last == draft)
    _ = await store.finish(all: true)
    #expect(store.active?.sets.last == draft)
    #expect(store.toast != nil)
  }
}

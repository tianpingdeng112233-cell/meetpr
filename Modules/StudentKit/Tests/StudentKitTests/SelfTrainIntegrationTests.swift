import CoreModels
import Foundation
import Networking
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor struct SelfTrainIntegrationTests {
  let file = URL.temporaryDirectory.appending(path: UUID().uuidString)

  func make(_ seed: SelfLedger, api: APIClient? = nil) -> SelfTrainStore {
    SelfTrainStore(
      student: UUID(), file: file, api: api ?? SelfDemo.client(seed), seed: seed, token: { "demo" })
  }

  func clean(_ store: SelfTrainStore) {
    store.stop()
    try? FileManager.default.removeItem(at: file)
  }

  @Test func pickerCreatesNamedDayAndAddsInOrder() throws {
    let store = make(SelfDemo.new.seed())
    defer { clean(store) }
    let picker = SelfExercisePicker(store: store, request: .createDay)
    let view = try picker.inspect().find(ExercisePicker.self).actualView()
    let back = try #require(store.ledger.catalog.values.first { $0.name == "杠铃划船" })
    let chest = try #require(store.ledger.catalog.values.first { $0.name == "上斜哑铃卧推" })
    #expect(view.editableTitle != nil)
    view.onComplete([back, chest])
    #expect(store.active == nil)
    #expect(store.ledger.days.last?.exerciseIds == [back.id, chest.id])
    #expect(SelfStats.name([back], language: .simplifiedChinese) == "背日")
    #expect(SelfStats.name([chest], language: .simplifiedChinese) == "胸日")
    store.acceptSelection([back.id], request: .browse)
    let adding = SelfExercisePicker(store: store, request: .browse)
    let browser = try adding.inspect().find(ExercisePicker.self).actualView()
    #expect(!browser.showsClose)
    guard case .ready(let catalog) = browser.source else {
      Issue.record("Missing system exercises")
      return
    }
    #expect(catalog.blocked[back.id] != nil)
    browser.onComplete([chest])
    #expect(store.active?.exercises.map(\.id) == [back.id, chest.id])
  }
}

extension SelfTrainIntegrationTests {
  @Test func calendarRoutesEmptyLiveAndFinishedDays() throws {
    let store = make(SelfDemo.new.seed())
    defer { clean(store) }
    let today = SelfClock.day(.now)
    let date = SelfClock.date(today)
    let yesterday = SelfClock.offset(today, by: -1)
    let exercise = try #require(store.ledger.days.first?.exerciseIds.first)
    let first = SelfClock.date(SelfClock.offset(today, by: -34))
    var past = SelfWorkout(
      start: first + 43200,
      exercises: [
        SelfMove(id: exercise, sets: [SelfSet(weight: 140, reps: 5, completed: first + 43300)])
      ])
    past.finish(at: first + 44000)
    store.commit { $0.save(past) }
    let data = store.ledger.calendar(today: today)
    #expect(data.days[date]?.target == .start)
    #expect(data.days[SelfClock.date(yesterday)]?.target == .log(yesterday))
    #expect(data.days[SelfClock.date(SelfClock.offset(today, by: 1))]?.target == nil)
    #expect(data.days[first]?.target == .detail(past.day))
    #expect(data.range.bounds.lowerBound == data.range.month(of: first))
    store.acceptSelection([exercise], request: .start)
    let live = try #require(store.active)
    let day = try #require(store.ledger.calendar(today: today).days[date])
    #expect(day.target == .resume)
    #expect(day.entries.count == 1)
    let list = try SelfCalendarList(store: store, day: today).inspect()
    let texts = list.findAll(ViewType.Text.self).compactMap { try? $0.string() }
    #expect(texts.contains(selfText("home.back")))
    #expect(texts.contains("140 × 5"))
    store.update { $0.edit(live.sets[0].id) { $0.reps = 5 } }
    #expect(store.finish(all: true) == .ready(1))
    store.acceptSelection([exercise], request: .start)
    let both = try #require(store.ledger.calendar(today: today).days[date])
    #expect(both.entries.count == 2)
    guard case .label(_, .filled, _, .detail(today), _) = both.entries.first,
      case .label(_, .green, _, .resume, _) = both.entries.last
    else {
      Issue.record("Expected detail then live workout")
      return
    }
  }
}

extension SelfTrainIntegrationTests {
  @Test func dayLimitDisablesCreationAndParksOnlyRejectedDay() async throws {
    let api = APIClient(transport: { request in
      if request.url?.path.contains("/days/") == true && request.httpMethod == "PUT" {
        return APIResponse(data: Data(#"{"error":"SELF_DAY_LIMIT"}"#.utf8), statusCode: 409)
      }
      return APIResponse(data: Data(), statusCode: 204)
    })
    var seed = SelfDemo.new.seed()
    let ids = seed.days[0].exerciseIds
    seed.days = (0..<49).map {
      SelfDayDTO(id: UUID(), name: "Day \($0)", position: $0, exerciseIds: ids)
    }
    let store = make(seed, api: api)
    defer { clean(store) }
    store.acceptSelection(ids, request: .createDay)
    store.acceptSelection(ids, request: .createDay)
    #expect(store.ledger.days.count == 50)
    let home = try SelfHome(store: store).inspect()
    #expect(try home.find(text: selfText("home.newDay")).isDisabled())
    store.record(.bench, weight: 110)
    await store.flush()
    #expect(store.ledger.dirtyEntries.isEmpty)
    #expect(store.ledger.dirtyDays.count == 1)
    #expect(!store.retryable)
    store.deleteDay(seed.days[0])
    await store.flush()
    #expect(!store.ledger.dirtyDays.contains(seed.days[0].id))
  }

  @Test func immediateCheckUsesLatestInputAndIdentity() throws {
    let store = make(SelfDemo.new.seed())
    defer { clean(store) }
    store.play(store.ledger.days[0])
    let move = try #require(store.active?.exercises.first)
    let stale = move.sets[0]
    store.update {
      $0.input("5", cell: SelfCell(id: stale.id, weight: false))
      $0.changeMove(move.id) { $0.sets.insert(SelfSet(), at: 0) }
    }
    #expect(store.tick(stale, move: move, keepChecked: true) == nil)
    #expect(store.active?.checked.map(\.id) == [stale.id])
    #expect(store.active?.checked.first?.reps == 5)
  }

  @Test func reflectionWritesOnlySmallDraftAndSurvivesRelaunch() throws {
    var seed = SelfDemo.regular.seed()
    let original = try #require(seed.history.first)
    for _ in 0..<1000 {
      var copy = original
      copy.id = UUID()
      seed.workouts[copy.id] = copy
    }
    let store = make(seed)
    defer { clean(store) }
    store.commit { _ in }
    store.rewardID = original.id
    let manager = FileManager.default
    let before = try manager.contentsOfDirectory(atPath: file.path).sorted()
    store.reflect(SelfReflection(goal: "first"))
    store.reflect(SelfReflection(goal: "a"))
    #expect(store.ledger.workout(original.id)?.payload.reflection?.goal == "a")
    #expect(store.ledger.history.first { $0.id == original.id }?.reflection.goal == "a")
    #expect(try manager.contentsOfDirectory(atPath: file.path).sorted() == before)
    #expect(try Data(contentsOf: file.appending(path: "draft.json")).count < 8192)
    let restored = make(SelfLedger())
    defer { restored.stop() }
    let saved = try #require(restored.ledger.workout(original.id))
    #expect(saved.reflection.goal == "a")
    #expect(restored.ledger.dirty[original.id] == saved.revision)
    #expect(saved.revision > original.revision)
  }
  @Test func halfStepEffortHasDescription() throws {
    let store = make(SelfDemo.new.seed())
    defer { clean(store) }
    let row = SelfSet(rpe: 6.5)
    let move = SelfMove(id: UUID(), sets: [row])
    let pad = SelfPad(
      store: store, move: move, row: row, cell: SelfCell(id: row.id, weight: true),
      selection: .constant(nil), input: .constant(nil))
    _ = try pad.inspect().find(text: SetEntryRPE.descriptions[3])
  }
}

extension SelfTrainIntegrationTests {
  @Test func deletionRequiresWarningBeforeAccountRequest() async {
    let store = make(SelfDemo.new.seed())
    defer { clean(store) }
    store.play(store.ledger.days[0])
    let account = InMemoryAccountRepository()
    var loggedOut = false
    let model = DeleteAccountViewModel(account: account, selfTrain: store) { loggedOut = true }
    model.confirmationText = DeleteAccountViewModel.requiredWord
    await model.submit()
    #expect(model.showsPendingWarning)
    #expect(await !account.deleted)
    #expect(!loggedOut)
    model.cancelPendingWarning()
    #expect(!model.showsPendingWarning)
    await model.submit()
    if let warningID = model.warningID { await model.uploadBeforeDeletion(for: warningID) }
    #expect(!model.showsPendingWarning)
    #expect(!store.pending)
    #expect(await !account.deleted)
    await model.submit()
    #expect(await account.deleted)
    #expect(loggedOut)
  }

  @Test func videoIntentSwitchesModeWithoutConsumingDestination() throws {
    let store = make(SelfDemo.regular.seed())
    defer { clean(store) }
    let target = UploadFailureDestination(setLogID: UUID(), trainingDate: .now)
    let navigation = PendingUploadFailure()
    navigation.receive(target)
    store.routeUploadFailure(navigation)
    #expect(store.ledger.mode == .coached)
    #expect(navigation.consume(for: store.student) == target)
    #expect(navigation.consume(for: store.student) == nil)
  }
}

extension SelfTrainIntegrationTests {
  @Test func pauseAfterRemainingCheckDoesNotShortenWorkout() {
    let now = Date.now
    let first = SelfSet(reps: 5)
    let second = SelfSet(reps: 5)
    var workout = SelfWorkout(start: now, exercises: [SelfMove(id: UUID(), sets: [first, second])])
    workout.check(first.id, at: now + 1200, rest: 0)
    workout.pause(at: now + 1210)
    workout.resume(at: now + 3070)
    workout.check(second.id, at: now + 3090, rest: 0)
    workout.check(second.id, at: now + 3100, rest: 0)
    workout.finish(at: now + 86400, automatic: true)
    #expect(workout.minutes == 20)
  }

  @Test func expandedAccessoryAndPrefillAreIndependent() throws {
    let seed = SelfDemo.regular.seed()
    let store = make(seed)
    defer { clean(store) }
    let main = try #require(seed.catalog.values.first { $0.mainLiftFamily == .squat })
    let back = try #require(seed.catalog.values.first { $0.name == "杠铃划船" })
    store.acceptSelection([main.id, back.id], request: .start)
    store.update { $0.expand(back.id) }
    let expanded = try #require(store.active?.exercises.first { !$0.collapsed })
    #expect(store.restSeconds(expanded.id) == store.ring.settings.accessorySeconds)
    let row = try #require(expanded.sets.first)
    store.update { $0.input("80", cell: SelfCell(id: row.id, weight: true)) }
    let edited = try #require(store.active?.sets.first { $0.id == row.id })
    #expect(!edited.suggested && edited.suggestedReps)
  }
}

extension SelfTrainIntegrationTests {
  @Test func addingAccessoryExpandsOnlyNewMoveAndNeverTruncates() throws {
    var seed = SelfDemo.regular.seed()
    let main = try #require(seed.catalog.values.first { $0.mainLiftFamily == .squat })
    let back = try #require(seed.catalog.values.first { $0.name == "杠铃划船" })
    for index in 0..<30 {
      let extra = Exercise(
        id: UUID(), name: "Exercise \(index)", exerciseType: .accessory,
        isCompetitionLift: false, muscleGroups: [.back], equipment: [],
        createdAt: .now)
      seed.catalog[extra.id] = extra
    }
    let store = make(seed)
    defer { clean(store) }
    store.acceptSelection([main.id], request: .start)
    store.acceptSelection([back.id], request: .add)
    #expect(store.active?.exercises.filter { !$0.collapsed }.map(\.id) == [back.id])
    let others = seed.catalog.keys.filter { $0 != main.id && $0 != back.id }
    store.acceptSelection(others, request: .add)
    #expect(store.active?.exercises.count == 2)
    store.acceptSelection(others, request: .createDay)
    #expect(store.ledger.days.isEmpty)
  }

  @Test func unhandledVideoTapDoesNotSwitchNextAccount() {
    let first = make(SelfDemo.regular.seed())
    defer { clean(first) }
    let navigation = PendingUploadFailure()
    navigation.receive(.init(setLogID: UUID(), trainingDate: .now))
    first.routeUploadFailure(navigation)
    first.stop()
    let next = SelfTrainStore(
      student: UUID(), file: file.appending(path: "next"),
      api: .shared, persona: .regular, token: { "demo" })
    defer { next.stop() }
    next.routeUploadFailure(navigation)
    #expect(next.ledger.mode == .independent)
    #expect(!next.pending)
  }

  @Test func catalogCanRetryAfterFirstFailure() async throws {
    let seed = SelfDemo.new.seed()
    let response = try MeetPRCodec.encoder.encode(
      ExercisesResponseDTO(exercises: Array(seed.catalog.values)))
    let server = CatalogServer()
    let api = APIClient(transport: { _ in try await server.fetch(response) })
    let store = make(SelfLedger(), api: api)
    defer { clean(store) }
    await store.loadCatalog()
    #expect(store.ledger.catalog.isEmpty)
    await store.loadCatalog()
    #expect(Set(store.ledger.catalog.keys) == Set(seed.catalog.keys))
  }

  private actor CatalogServer {
    var first = true
    func fetch(_ data: Data) throws -> APIResponse {
      if first {
        first = false
        throw URLError(.notConnectedToInternet)
      }
      return APIResponse(data: data, statusCode: 200)
    }
  }
}

extension SelfTrainIntegrationTests {
  @Test func pickerDisablesAlreadyAddedAndTargetsFirstNewExercise() throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let store = make(SelfDemo.new.seed())
    defer { store.stop() }
    let original = store.ledger.days[0].exerciseIds[0]
    let second = store.ledger.days[0].exerciseIds[1]
    let last = store.ledger.days[1].exerciseIds[0]
    store.acceptSelection([original], request: .start)
    for request in [SelfPickerRequest.add, .browse] {
      let picker = SelfExercisePicker(store: store, request: request)
      let view = try picker.inspect().find(ExercisePicker.self).actualView()
      guard case .ready(let catalog) = view.source else {
        Issue.record("Missing catalog")
        return
      }
      #expect(catalog.blocked[original]?.subtitle == ExercisePickerCopy.added.text)
      #expect(catalog.blocked[second] == nil)
      var selection = ExercisePickerState()
      #expect(selection.toggle(original, in: catalog) == ExercisePickerCopy.added.text)
      #expect(selection.selected.isEmpty)
    }
    store.acceptSelection([original, second, last], request: .add)
    #expect(store.active?.exercises.map(\.id) == [original, second, last])
    #expect(store.addedMoveID == second)
    #expect(store.active?.exercises.first { !$0.collapsed }?.id == second)
  }

  @Test func twiceTodayShowsBothEntriesAndLatestWeekLabel() throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let store = make(SelfDemo.new.seed())
    defer { store.stop() }
    let today = SelfClock.day(.now)
    let start = SelfClock.date(today) + 28800
    for (index, name) in ["Morning", "Evening"].enumerated() {
      let time = start + Double(index * 36000)
      let move = SelfMove(id: UUID(), sets: [SelfSet(reps: 3, completed: time)])
      var workout = SelfWorkout(start: time, exercises: [move])
      workout.name = name
      store.start(workout)
      #expect(store.finish(all: false, now: time + 60) == .ready(0))
    }
    let data = store.ledger.calendar(today: today)
    let day = try #require(data.days[SelfClock.date(today)])
    #expect(day.entries.count == 2)
    #expect(store.ledger.history.map(\.name) == ["Evening", "Morning"])
    #expect(store.ledger.weekCount(through: today) == 2)
    _ = try SelfHome(store: store).inspect().find(text: "Even")
  }

  @Test func backfillHasNeitherRingNorTimer() throws {
    defer { try? FileManager.default.removeItem(at: file) }
    let store = make(SelfDemo.new.seed())
    defer { store.stop() }
    let yesterday = SelfClock.offset(SelfClock.day(.now), by: -1)
    store.play(store.ledger.days[0], past: yesterday)
    let row = try #require(store.active?.sets.first)
    store.update {
      $0.edit(row.id) { $0.reps = 5 }
      $0.check(row.id, at: .now, rest: 120)
    }
    let workout = try #require(store.active)
    let view = try SelfTraining(store: store, workout: workout).inspect()
    _ = try view.find(text: selfText("workout.finishPast"))
    #expect(view.findAll(RestTimerOverlay.self).isEmpty)
    #expect(workout.rest == nil)
    #expect(workout.minutes == nil)
  }

}

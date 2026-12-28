import Foundation
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor @Test(arguments: [true, false])
func coachedReloadPreservesOpenRingSettings(first: Bool) throws {
  let suite = UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let preferences = UserDefaultsRestTimerSettingsStore(defaults: defaults)
  let student = UUID()
  let ring = RestRingSession(controller: NoOpRestTimerActivityController())
  ring.configure(student: student, preferences: preferences)
  if first {
    ring.updatePresentationContext(isTrainable: true, hasOtherPresentation: false)
    ring.firstSettingsDidAppear()
  } else {
    ring.openSettings()
  }
  ring.settings.mainSeconds = 240
  ring.settings.accessorySeconds = 120
  ring.settings.sound.toggle()
  ring.settings.vibration.toggle()
  let edited = ring.settings
  ring.configure(student: student, preferences: preferences)
  #expect(ring.settings == edited)
  ring.dismiss()
  #expect(preferences.ringSettings(for: student) == edited)
  var changed = edited
  changed.mainSeconds = 300
  preferences.saveRingSettings(changed, for: student)
  ring.configure(student: student, preferences: preferences)
  #expect(ring.settings == changed)
}

@MainActor @Test func failedGateAllowsAnotherLogoutAfterCancellingOrReturning() async throws {
  let gate = makeGate(mine: .failure(URLError(.notConnectedToInternet))).gate
  await gate.load()
  #expect(gate.state == .failed)
  let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: file) }
  var seed = SelfLedger()
  seed.save(SelfWorkout(start: .now, exercises: []))
  let store = SelfTrainStore(
    student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "test" })
  defer { store.stop() }
  await gate.requestLogout {
    await store.requestExit(checkCoach: false) { Issue.record("Cancelled logout ran") }
  }
  try #require(store.exitWarning != nil)
  store.cancelExit()
  #expect(!gate.isLoggingOut)
  var attempts = 0
  await gate.requestLogout {
    #expect(gate.isLoggingOut)
    attempts += 1
  }
  #expect(!gate.isLoggingOut)
  #expect(attempts == 1)
}

@MainActor @Test func offlineBindRetryCanReturnOnlyWhenSelfModeAvailable() async throws {
  let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: file) }
  let seed = SelfDemo.regular.seed()
  let student = UUID()
  let store = SelfTrainStore(
    student: student, file: file, api: SelfDemo.client(seed), seed: seed,
    token: { throw URLError(.notConnectedToInternet) })
  defer { store.stop() }
  await store.choose(.coached)
  let restored = SelfTrainStore(
    launching: student, file: file, api: SelfDemo.client(seed),
    token: { throw URLError(.notConnectedToInternet) })
  defer { restored.stop() }
  let recovery = SelfTrainRecovery(store: restored)
  try recovery.inspect().find(button: selfText("mode.nameSelf")).tap()
  await restored.finishEdits()
  #expect(restored.ledger.mode == .independent)
  #expect(restored.ledger.modePending)
  #expect(restored.ledger.days == seed.days)
  let legacy = SelfTrainStore(
    student: UUID(), file: file.appending(path: "legacy"), api: SelfDemo.client(seed),
    token: { "test" })
  defer { legacy.stop() }
  #expect(try SelfTrainRecovery(store: legacy).inspect().findAll(ViewType.Button.self).isEmpty)
}

@MainActor @Test func invitePageOffersTrainingAloneOnlyWhenGivenAnAction() throws {
  func page(_ alone: (() -> Void)?) -> EnterCodeView {
    EnterCodeView(
      viewModel: EnterCodeViewModel(
        studentId: UUID(), bind: ScriptedBindRepository(), stash: StashSpy(),
        isOnboardingComplete: { true }),
      notice: nil, onTrainAlone: alone, onSubmitted: { _ in })
  }
  var taps = 0
  try page { taps += 1 }.inspect().find(button: selfText("mode.noCoach")).tap()
  #expect(taps == 1)
  #expect(throws: (any Error).self) {
    try page(nil).inspect().find(button: selfText("mode.noCoach"))
  }
}

@MainActor @Test(arguments: [true, false])
func onlyCurrentInvitationOverridesSavedMode(invited: Bool) async throws {
  let student = BindFixtures.studentId
  let code = BindFixtures.pendingCode()
  let stash = StashSpy(seed: [student: code])
  let gate = makeGate(mine: .success(nil), stash: stash, onboardingComplete: false).gate
  await gate.handleHandoff(.savedForLater)
  let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: file) }
  var seed = SelfDemo.regular.seed()
  try SelfStorage(directory: file).write(&seed, replacing: nil)
  let store = SelfTrainStore(
    launching: student, file: file, api: SelfDemo.client(seed),
    token: { throw URLError(.notConnectedToInternet) })
  defer { store.stop() }
  await store.launch(invited: invited)
  #expect(store.ledger.mode == (invited ? .coached : .independent))
  #expect(stash.peek(studentId: student)?.code == code.code)
}

@MainActor @Test(arguments: [true, false])
func restExpiryPreservesDeletionUndo(removeMove: Bool) async throws {
  let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: file) }
  let row = SelfSet(reps: 5)
  let move = SelfMove(id: UUID(), sets: [SelfSet(reps: 3), SelfSet(reps: 2)])
  let start = Date.now - 200
  var workout = SelfWorkout(start: start, exercises: [SelfMove(id: UUID(), sets: [row]), move])
  workout.check(row.id, at: start, rest: 120)
  var seed = SelfLedger()
  seed.mode = .independent
  seed.save(workout)
  let store = SelfTrainStore(
    student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "test" })
  defer { store.stop() }
  store.syncRing()
  let trigger = try #require(store.ringTrigger)
  await store.update(undo: "deleted") { value in
    if removeMove {
      value.exercises.removeLast()
    } else {
      value.changeMove(move.id) { $0.sets.removeLast() }
    }
  }
  try #require(store.undoable)
  await store.persistRing(nil, for: trigger)
  let disk = SelfStorage(directory: file)
  #expect(try disk.load()?.active?.rest == nil)
  #expect(store.undoable)
  await store.undo()
  #expect(store.active?.exercises == workout.exercises)
  #expect(store.active?.rest == nil)
  #expect(try disk.load()?.active?.rest == nil)
}

@MainActor @Test func historySetCardsWrapWholeGroupsAndConstrainOversizeText() throws {
  func render(_ sets: [SelfSet], width: CGFloat? = nil, size: DynamicTypeSize = .large) throws
    -> CGSize
  {
    let cards = SelfSetCards(move: SelfMove(id: UUID(), sets: sets)) { _ in }
    let renderer = ImageRenderer(content: cards.dynamicTypeSize(size))
    renderer.proposedSize = ProposedViewSize(width: width, height: nil)
    let image = try #require(renderer.cgImage)
    return CGSize(width: image.width, height: image.height)
  }

  let long = SelfSet(weight: 142.5, reps: 5, rpe: 8, completed: .now)
  let short = SelfSet(weight: 20, reps: 3, completed: .now)
  let first = try render([long])
  let second = try render([short])
  #expect(first.width > second.width)
  #expect(first.height == second.height)
  let combined = first.width + second.width + 6
  #expect(try render([long, short], width: combined).height == first.height)
  #expect(try render([long, short], width: combined - 2).height == first.height * 2 + 6)
  let large = try render([long], width: first.width - 18, size: .accessibility5)
  #expect(large.width <= first.width - 18)
  #expect(large.height > first.height)
}

@MainActor @Test func closingFirstSettingsForAnotherPresentationSavesEdits() {
  let ring = RestRingSession(controller: NoOpRestTimerActivityController())
  var saved = RestRingSettings()
  ring.configure(student: UUID(), settings: saved) { saved = $0 }
  ring.updatePresentationContext(isTrainable: true, hasOtherPresentation: false)
  ring.firstSettingsDidAppear()
  ring.settings.mainSeconds = 255
  ring.updatePresentationContext(isTrainable: false, hasOtherPresentation: true)
  #expect(saved.mainSeconds == 255)
}

@MainActor @Test(arguments: [true, false])
func offlineRecoveryRequiresPriorSelfMode(previouslySelf: Bool) async throws {
  let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: file) }
  let student = UUID()
  var seed = SelfLedger()
  seed.available = true
  let store = SelfTrainStore(
    student: student, file: file, api: SelfDemo.client(seed), seed: seed,
    token: {
      guard previouslySelf else { throw URLError(.notConnectedToInternet) }
      return "test"
    })
  defer { store.stop() }
  if previouslySelf {
    await store.choose(.independent)
    await store.flush()
  }
  await store.choose(.coached)
  await store.flush()
  #expect(store.ledger.modePending != previouslySelf)
  let cold = SelfTrainStore(
    launching: student, file: file, api: SelfDemo.client(seed),
    token: { throw URLError(.notConnectedToInternet) })
  defer { cold.stop() }
  await cold.refresh(launch: true)
  #expect(!cold.loadedDetails)
  let buttons = try SelfTrainRecovery(store: cold).inspect().findAll(ViewType.Button.self)
  #expect(buttons.count == (previouslySelf ? 1 : 0))
}

@MainActor @Test func serverSelfModeSurvivesCoachedMetadataWrite() async throws {
  let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: file) }
  let student = UUID()
  let api = SelfDemo.client(SelfDemo.regular.seed())
  let store = SelfTrainStore(launching: student, file: file, api: api, token: { "test" })
  await store.refresh(launch: true)
  #expect(store.ledger.mode == .independent)
  store.stop()
  let next = SelfTrainStore(launching: student, file: file, api: api, token: { "test" })
  defer { next.stop() }
  await next.choose(.coached)
  await next.flush()
  let storage = SelfStorage(directory: file)
  #expect(try storage.mode()?.everSelf == true)
  #expect(try storage.load()?.everSelf == true)
}

import CoreModels
import Foundation
import Networking
import Observation

@Observable @MainActor final class SelfTrainStore {
  let student: UUID
  var onAccountDeleted: (@MainActor () async -> Void)?
  private let storage: SelfStorage
  private var persisted = false
  let api: APIClient
  let token: @Sendable () async throws -> String
  let ring: RestRingSession
  private(set) var ledger: SelfLedger
  private var unsavedEdit: SelfWorkout?
  private var writeFailed = false
  var storageError: Bool { writeFailed || unsavedEdit != nil }
  var needsSyncWarning: Bool { storageError || !ledger.dirty.isEmpty }
  private var unreadable = false
  var choice = false
  var coachIntent = false
  var stopped = false
  var modeVersion = 0
  @ObservationIgnored var pickerCache: (blocked: Set<UUID>, catalog: ExercisePickerCatalog)?
  @ObservationIgnored var sending = false
  @ObservationIgnored var parked: [SelfWrite] = []
  @ObservationIgnored var undoSource: SelfWorkout?
  @ObservationIgnored var profileWrites = 0
  @ObservationIgnored var pulling = false
  @ObservationIgnored var lastFullPull: Date?
  @ObservationIgnored var refreshing = false
  @ObservationIgnored var retry = 1
  @ObservationIgnored var scheduled: Task<Void, Never>?
  @ObservationIgnored var restore: SelfWorkout?
  private(set) var latestMoves: [UUID: (SelfWorkout, SelfMove)] = [:]
  private(set) var performanceVersion = 0
  var active: SelfWorkout? { ledger.active }
  var editingWorkout: SelfWorkout? { unsavedEdit ?? active }
  var pending: Bool {
    !ledger.dirty.isEmpty || ledger.modePending || !ledger.dirtyDays.isEmpty
      || !ledger.dirtyEntries.isEmpty
  }
  var canStart: Bool { active?.checked.isEmpty != false }
  var picker: SelfPickerRequest?
  var loadingCatalog = false
  var addedMoveID: UUID?
  var showWorkout = false
  var rewardID: UUID?
  var reviewing = false
  var toast: String?
  var undoable = false
  private var deletedDay: SelfDayDTO?
  private var toastTask: Task<Void, Never>?

  init(
    student: UUID, file: URL, api: APIClient, controller: (any RestTimerActivityControlling)? = nil,
    seed: SelfLedger = SelfLedger(), persona: SelfDemo? = nil,
    token: @escaping @Sendable () async throws -> String
  ) {
    self.student = student
    let storage = SelfStorage(directory: file)
    self.storage = storage
    self.token = token
    var failed = false
    let loaded: SelfLedger?
    do { loaded = try storage.load() } catch {
      loaded = nil
      failed = true
    }
    let initial = loaded ?? persona?.seed() ?? seed
    ledger = initial
    persisted = loaded != nil
    self.api = persona == nil ? api : SelfDemo.client(initial)
    ring = RestRingSession(
      controller: controller ?? NoOpRestTimerActivityController(), feedback: RestRingFeedback.emit)
    writeFailed = failed
    unreadable = failed
    ring.capture = { nil }
    indexHistory()
  }

  private func indexHistory() {
    var result: [UUID: (SelfWorkout, SelfMove)] = [:]
    for workout in ledger.history {
      for move in workout.exercises where result[move.id] == nil && !move.checked.isEmpty {
        result[move.id] = (workout, move)
      }
    }
    latestMoves = result
  }

  func configureRing() {
    let student = self.student
    let preferences = UserDefaultsRestTimerSettingsStore()
    ring.configure(student: student, settings: preferences.ringSettings(for: student)) {
      preferences.saveRingSettings($0, for: student)
    }
  }

  @discardableResult func commit(_ change: (inout SelfLedger) -> Void) -> Bool {
    guard !stopped, !unreadable else { return false }
    var copy = ledger
    change(&copy)
    do {
      try storage.write(&copy, replacing: persisted ? ledger : nil)
      persisted = true
      writeFailed = false
      let historyChanged =
        copy.slots.history != ledger.slots.history
        || copy.slots.coached != ledger.slots.coached
      if historyChanged || copy.slots.catalog != ledger.slots.catalog
        || copy.entries != ledger.entries
      {
        pickerCache = nil
        performanceVersion += 1
      }
      if copy.activeID != unsavedEdit?.id { unsavedEdit = nil }
      ledger = copy
      if historyChanged { indexHistory() }
      return true
    } catch {
      writeFailed = true
      return false
    }
  }

  func start(_ workout: SelfWorkout, resuming original: SelfWorkout? = nil) {
    guard canStart, !workout.coached, workout.finished == nil else { return }
    let old = active
    let source = ledger.resumedFrom
    guard
      commit({ state in
        if let old { state.discard(old.id) }
        state.resumedFrom = original
        state.save(workout)
      })
    else { return }
    if var old {
      old.revision = ledger.dirty[old.id] ?? old.revision
      notify(selfText("home.switched", ["name": ledger.title(workout)]), undo: old)
      undoSource = source
    }
    addedMoveID = nil
    showWorkout = true
    schedule()
  }

  func update(undo message: String? = nil, _ change: (inout SelfWorkout) -> Void) {
    guard var value = editingWorkout else { return }
    let old = value
    change(&value)
    if let trigger = value.rest?.setID, !value.checked.contains(where: { $0.id == trigger }) {
      value.rest = nil
    }
    guard value != old || unsavedEdit != nil else { return }
    guard commit({ $0.save(value) }) else {
      // Preserve input for a retry, but never replay a failed deletion or check on a later tap.
      if value.exercises.map(\.id) == old.exercises.map(\.id),
        value.sets.map(\.id) == old.sets.map(\.id),
        value.checked.map(\.id) == old.checked.map(\.id)
      {
        unsavedEdit = value
      }
      return
    }
    unsavedEdit = nil
    if let message { notify(message, undo: old) } else if undoable { clearNotice() }
    schedule()
  }

  func finish(all: Bool, now: Date = .now) -> SelfWorkout.Completion {
    guard var value = editingWorkout else { return .empty }
    let old = value
    let result = value.complete(at: now, all: all)
    guard case .ready(let count) = result else { return result }
    let source = ledger.resumedFrom
    guard
      commit({
        $0.save(value)
        $0.resumedFrom = nil
      })
    else { return .empty }
    clearNotice()
    if count > 0 { notify(selfText("workout.filled", ["n": String(count)]), undo: old) }
    if undoable { undoSource = source }
    rewardID = value.id
    reviewing = false
    showWorkout = false
    schedule(immediate: true)
    return result
  }

  func closeIfNeeded(at now: Date = .now) {
    guard var workout = editingWorkout, workout.shouldClose(at: now) else { return }
    workout.finish(at: now, automatic: true)
    guard
      commit({
        if workout.checked.isEmpty { $0.discard(workout.id) } else { $0.save(workout) }
        $0.resumedFrom = nil
      })
    else { return }
    clearNotice()
    showWorkout = false
    schedule(immediate: true)
  }

  func discard() {
    guard let active, commit({ $0.discard(active.id) }) else { return }
    showWorkout = false
    notify(selfText("workout.discarded"))
    schedule(immediate: true)
  }

  func reflect(_ reflection: SelfReflection) {
    guard let rewardID, let workout = ledger.workout(rewardID), workout.finished != nil else {
      return
    }
    let revision = workout.revision + 1
    commit {
      if $0.reflectionEdit?.id != rewardID { $0.foldReflection() }
      $0.dirty[rewardID] = revision
      $0.reflectionEdit = .init(id: rewardID, revision: revision, reflection: reflection)
    }
    schedule()
  }

}

extension SelfTrainStore {
  func deleteDay(_ day: SelfDayDTO) {
    guard ledger.days.contains(day) else { return }
    setDay(day, remove: true)
    guard !storageError else { return }
    notify(selfText("home.deleted", ["name": day.name]))
    deletedDay = day
    undoable = true
  }

  func undo() {
    if let deletedDay {
      setDay(deletedDay)
      if ledger.days.contains(deletedDay) { clearNotice() }
      return
    }
    guard var restore, undoable else { return }
    if let completed = ledger.workout(restore.id), completed.finished != nil {
      restore.reflection = completed.reflection
    }
    guard
      commit({ state in
        if let current = state.active, current.id != restore.id { state.discard(current.id) }
        state.resumedFrom = undoSource
        state.save(restore)
      })
    else { return }
    unsavedEdit = nil
    clearNotice()
    rewardID = nil
    showWorkout = true
    schedule(immediate: true)
  }

  func clearNotice() {
    toastTask?.cancel()
    deletedDay = nil
    undoable = false
    restore = nil
    undoSource = nil
    toast = nil
  }

  func notify(_ text: String, undo snapshot: SelfWorkout? = nil) {
    clearNotice()
    restore = snapshot
    undoSource = ledger.resumedFrom
    undoable = snapshot != nil
    toast = text
    toastTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(5))
      if !Task.isCancelled { self?.clearNotice() }
    }
  }

  func stop() {
    stopped = true
    scheduled?.cancel()
    clearNotice()
    if ring.model.phase != .idle { ring.end() }
  }
}

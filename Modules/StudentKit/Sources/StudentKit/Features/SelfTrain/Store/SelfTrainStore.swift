import CoreModels
import Foundation
import Networking
import Observation

@Observable @MainActor final class SelfTrainStore {
  var coachedSession: (() throws -> StudentSetSyncSession)?
  var exitWarning: SelfExitWarning?
  let student: UUID
  var onAccountDeleted: (@MainActor () async -> Void)?
  private let disk: SelfDisk
  private(set) var loadedDetails: Bool
  @ObservationIgnored private var writing = false
  @ObservationIgnored private var waiters: [CheckedContinuation<Void, Never>] = []
  @ObservationIgnored private var lastAction: Task<Void, Never>?
  private var persisted = false
  let api: APIClient
  let token: @Sendable () async throws -> String
  let ring: RestRingSession
  @ObservationIgnored var ringTrigger: SelfRingTrigger?
  private(set) var ledger: SelfLedger
  var unsavedEdit: SelfWorkout?
  private var writeFailed = false
  var storageError: Bool { writeFailed || unsavedEdit != nil }
  var needsSyncWarning: Bool { storageError || !ledger.dirty.isEmpty }
  private(set) var unreadable = false
  var choice = false
  var coachIntent = false
  var stopped = false
  var modeVersion = 0
  @ObservationIgnored var homeCache: SelfHomeData?
  @ObservationIgnored var pickerCache: (blocked: Set<UUID>, catalog: ExercisePickerCatalog)?
  @ObservationIgnored var sending = false
  @ObservationIgnored var flushRequested = false
  @ObservationIgnored var parked: [SelfWrite] = []
  @ObservationIgnored var undoSource: SelfWorkout?
  @ObservationIgnored var profileWrites = 0
  @ObservationIgnored var pulling = false
  @ObservationIgnored var lastFullPull: Date?
  @ObservationIgnored var refreshVersion: Int?
  @ObservationIgnored var retry = 1
  @ObservationIgnored var scheduled: Task<Void, Never>?
  @ObservationIgnored var restore: SelfWorkout?
  private(set) var latestMoves: [UUID: (SelfWorkout, SelfMove)] = [:]
  private(set) var performanceVersion = 0
  var active: SelfWorkout? { ledger.active }
  var editingWorkout: SelfWorkout? { unsavedEdit ?? active }
  var canStart: Bool { active?.checked.isEmpty != false }
  @ObservationIgnored var seedVideos: [String: SelfTrainSeed.Video] = [:]
  @ObservationIgnored var cameraPresented = false
  @ObservationIgnored var deferredCoach: DeferredCoach?
  @ObservationIgnored var pendingVideos: [(SelfVideoTarget, String)] = []
  var chatPush: SelfChatPush?
  var picker: SelfPickerRequest? {
    didSet { if picker != oldValue { cancelChatPush() } }
  }
  var loadingCatalog = false
  var addedMoveID: UUID?
  var showWorkout = false {
    didSet { if showWorkout != oldValue { cancelChatPush() } }
  }
  var rewardID: UUID?
  var reviewing = false
  var toast: String?
  var undoable = false
  private var deletedDay: SelfDayDTO?
  private var undoRevision: Int?
  private var undoActiveID: UUID?
  private var toastTask: Task<Void, Never>?

  convenience init(
    launching student: UUID, file: URL, api: APIClient,
    controller: (any RestTimerActivityControlling)? = nil,
    token: @escaping @Sendable () async throws -> String
  ) {
    let storage = SelfStorage(directory: file)
    self.init(
      student: student, storage: storage, api: api, controller: controller,
      snapshot: Result { try storage.mode() }, token: token)
  }

  init(
    student: UUID, storage: SelfStorage, api: APIClient,
    controller: (any RestTimerActivityControlling)?, snapshot: Result<SelfLedger?, Error>,
    seed: SelfLedger? = nil, token: @escaping @Sendable () async throws -> String
  ) {
    self.student = student
    disk = SelfDisk(storage: storage)
    loadedDetails = seed != nil
    self.token = token
    let loaded = try? snapshot.get()
    ledger = loaded ?? seed ?? SelfLedger()
    persisted = loaded != nil
    self.api = api
    ring = RestRingSession(
      controller: controller ?? NoOpRestTimerActivityController(), feedback: RestRingFeedback.emit)
    if case .failure = snapshot {
      writeFailed = true
      unreadable = true
    }
    ring.capture = { nil }
    if seed != nil { latestMoves = ledger.moveIndex }
  }

  // Keep gestures in order, including input immediately followed by a tick or a finish.
  func enqueue(_ action: @escaping @MainActor () async -> Void) {
    lastAction = Task { [lastAction] in
      await lastAction?.value
      if !stopped { await action() }
    }
  }

  func finishEdits() async { await lastAction?.value }

  // Keep the read-modify-publish boundary exclusive across actor suspension.
  private func acquire() async {
    if writing {
      await withCheckedContinuation { waiters.append($0) }
    } else {
      writing = true
    }
  }

  private func release() {
    if waiters.isEmpty { writing = false } else { waiters.removeFirst().resume() }
  }

  func loadDetails() async -> Bool {
    await acquire()
    defer { release() }
    guard !stopped else { return false }
    if loadedDetails && !unreadable { return true }
    do {
      if let saved = try await disk.read() {
        if saved.repaired { notify(selfText("storage.failed")) }
        persisted = true
        ledger = saved.ledger
        latestMoves = saved.index ?? [:]
        performanceVersion += 1
      } else if persisted {
        throw CocoaError(.fileReadCorruptFile)
      }
      loadedDetails = true
      unreadable = false
      writeFailed = false
      return true
    } catch {
      unreadable = true
      writeFailed = true
      return false
    }
  }

  func deferredCount() -> Int {
    guard !loadedDetails else { return 0 }
    do { return try disk.storage.pendingWorkouts() } catch {
      writeFailed = true
      return 1
    }
  }

  func exportRows() async throws -> [String] {
    await finishEdits()
    return try await disk.export(loadedDetails ? ledger : nil)
  }

  @discardableResult func commit(_ change: (inout SelfLedger) -> Void) async -> Bool {
    await transact { state in
      change(&state)
      return true
    }
  }

  // A stale action can decline the write without publishing a new draft or clearing an error.
  @discardableResult func transact(_ change: (inout SelfLedger) -> Bool) async -> Bool {
    await acquire()
    defer { release() }
    guard !stopped, !unreadable else { return false }
    var copy = ledger
    guard change(&copy) else { return false }
    applyPendingVideos(to: &copy)
    do {
      let saved = try await disk.save(
        copy, previous: ledger, persisted: persisted, modeOnly: !loadedDetails)
      finishPendingVideos()
      copy = saved.ledger
      persisted = true
      writeFailed = false
      if saved.index != nil || saved.catalogChanged
        || copy.entries != ledger.entries || copy.days != ledger.days
      {
        pickerCache = nil
        performanceVersion += 1
      }
      if copy.reflectionEdit?.revision != ledger.reflectionEdit?.revision { homeCache = nil }
      if copy.activeID != unsavedEdit?.id { unsavedEdit = nil }
      if copy.active?.rest == nil, unsavedEdit?.rest == ledger.active?.rest {
        unsavedEdit?.rest = nil
      }
      ledger = copy
      if let index = saved.index { latestMoves = index }
      return true
    } catch {
      writeFailed = true
      return false
    }
  }
}

extension SelfTrainStore {
  // After a cross-device merge, drafts may exceed the upload limits.
  // Keep all local rows editable and only reject checks that exceed the wire format.
  private func fitsUploadLimits(_ workout: SelfWorkout) -> Bool {
    if workout.exercises.count > 30 && workout.exercises.filter({ !$0.checked.isEmpty }).count > 30
    {
      notify(selfText("exerciseLimit"))
      return false
    }
    if workout.exercises.contains(where: { $0.sets.count > 50 && $0.checked.count > 50 }) {
      let limit = selfText("workout.sets", ["n": "50"])
      notify(StudentStrings.replacing(.cameraRecorderComponents001, values: [limit]))
      return false
    }
    return true
  }

  func update(undo message: String? = nil, _ change: (inout SelfWorkout) -> Void) async {
    guard let id = active?.id else { return }
    var before: SelfWorkout?
    var retryEdit: SelfWorkout?
    let saved = await transact { state in
      guard state.activeID == id, var value = editingWorkout else { return false }
      let old = value
      change(&value)
      if let trigger = value.rest?.setID, !value.checked.contains(where: { $0.id == trigger }) {
        value.rest = nil
      }
      guard value != old || unsavedEdit != nil, fitsUploadLimits(value) else { return false }
      before = withPendingVideos(old)
      // Preserve input for retry, never a failed deletion or check.
      if value.exercises.map(\.id) == old.exercises.map(\.id),
        value.sets.map(\.id) == old.sets.map(\.id),
        value.checked.map(\.id) == old.checked.map(\.id)
      {
        retryEdit = value
      }
      state.save(value)
      return true
    }
    guard let before else { return }
    unsavedEdit = saved ? nil : retryEdit ?? unsavedEdit
    guard saved else { return }
    if let message { notify(message, undo: before) } else if undoable { clearNotice() }
    schedule()
  }

  func finish(all: Bool, now: Date = .now) async -> SelfWorkout.Completion {
    guard let id = active?.id else { return .empty }
    var result = SelfWorkout.Completion.empty
    var undo: SelfWorkout?
    var source: SelfWorkout?
    let saved = await transact { state in
      guard state.activeID == id, var value = editingWorkout else { return false }
      let old = value
      result = value.complete(at: now, all: all)
      guard case .ready = result, fitsUploadLimits(value) else { return false }
      if value.checked.count > old.checked.count { undo = withPendingVideos(old) }
      source = withPendingVideos(state.resumedFrom)
      state.save(value)
      state.resumedFrom = nil
      return true
    }
    guard case .ready(let count) = result else { return result }
    guard saved else { return .empty }
    clearNotice()
    if let undo {
      notify(selfText("workout.filled", ["n": String(count)]), undo: undo)
      undoSource = source
    }
    rewardID = id
    reviewing = false
    showWorkout = false
    schedule(immediate: true)
    return result
  }

  func closeIfNeeded(at now: Date = .now) async {
    let saved = await transact { state in
      guard var workout = editingWorkout, workout.shouldClose(at: now) else { return false }
      workout.finish(at: now, automatic: true)
      if workout.checked.isEmpty { state.discard(workout.id) } else { state.save(workout) }
      state.resumedFrom = nil
      return true
    }
    guard saved else { return }
    clearNotice()
    showWorkout = false
    schedule(immediate: true)
  }

  func discard() async {
    guard let id = active?.id else { return }
    let saved = await transact { state in
      guard state.activeID == id else { return false }
      state.discard(id)
      return true
    }
    guard saved else { return }
    showWorkout = false
    notify(selfText("workout.discarded"))
    schedule(immediate: true)
  }
}

extension SelfTrainStore {
  func deleteDay(_ day: SelfDayDTO) async {
    var deleted: SelfDayDTO?
    let saved = await transact { state in
      guard let index = state.days.firstIndex(where: { $0.id == day.id }) else { return false }
      deleted = state.days.remove(at: index)
      state.deletedDays = (state.deletedDays ?? []).union([day.id])
      state.dirtyDays.insert(day.id)
      return true
    }
    guard saved, let deleted else { return }
    schedule()
    notify(selfText("home.deleted", ["name": deleted.name]))
    deletedDay = deleted
    undoable = true
  }

  func undo() async {
    if let deletedDay {
      await setDay(deletedDay)
      if ledger.days.contains(deletedDay) { clearNotice() }
      return
    }
    let saved = await transact { state in
      guard var restore, undoable, state.activeID == undoActiveID,
        let undoRevision,
        state.revision(of: restore.id) == undoRevision
          || state.workouts[restore.id]?.revision == undoRevision
      else { return false }
      // Undo only the generation that produced this notice. Never rewind a remote edit.
      if let current = state.active, current.id != restore.id { state.discard(current.id) }
      if let completed = state.workout(restore.id) { restore.reflection = completed.reflection }
      state.resumedFrom = undoSource
      if restore.pausedAt == nil, let rest = restore.rest, rest.end <= .now {
        restore.rest = nil
      }
      state.save(restore)
      return true
    }
    guard saved else { return }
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
    undoRevision = snapshot.flatMap { ledger.revision(of: $0.id) }
    undoActiveID = ledger.activeID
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
    deferredCoach = nil
    pendingVideos = []
    cameraPresented = false
    cancelChatPush()
    cancelExit()
    coachedSession = nil
    onAccountDeleted = nil
    scheduled?.cancel()
    clearNotice()
    ring.reminders.coached?.end()
    if ring.model.phase != .idle { ring.end() }
  }
}

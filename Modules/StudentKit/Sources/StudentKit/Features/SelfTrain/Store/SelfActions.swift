import CoreModels
import Foundation
import Networking

enum SelfPickerRequest: Hashable {
  case start, browse
  case backfill(String)
  case add
  case createDay
}

extension SelfTrainStore {
  func start(_ workout: SelfWorkout) async {
    await begin { _ in workout }
  }

  func begin(
    resuming id: UUID? = nil, make: (SelfLedger) -> SelfWorkout? = { _ in nil }
  ) async {
    var old: SelfWorkout?
    var source: SelfWorkout?
    let saved = await transact { state in
      guard state.active?.checked.isEmpty != false else { return false }
      let original = id.flatMap { state.workout($0) }
      let workout: SelfWorkout
      if let id {
        guard var current = original, state.activeID != id, current.day == SelfClock.day(.now),
          !current.coached
        else { return false }
        current.reopen(at: .now)
        workout = current
      } else {
        guard let new = make(state), !new.coached, new.finished == nil,
          state.workout(new.id) == nil, state.deletions[new.id] == nil
        else { return false }
        workout = new
      }
      old = withPendingVideos(editingWorkout)
      source = withPendingVideos(state.resumedFrom)
      if let old { state.discard(old.id) }
      state.resumedFrom = original
      state.save(workout)
      return true
    }
    guard saved, let workout = active else { return }
    if let old {
      notify(selfText("home.switched", ["name": ledger.title(workout)]), undo: old)
      undoSource = source
    }
    addedMoveID = nil
    showWorkout = true
    schedule()
  }

  func reflect(_ id: UUID, field: WritableKeyPath<SelfReflection, String>, value: String) async {
    let saved = await transact { state in
      guard var workout = state.workout(id), workout.finished != nil else { return false }
      workout.reflection[keyPath: field] = value.selfLimited(200)
      if state.reflectionEdit?.id != id { state.foldReflection() }
      let revision = workout.revision + 1
      state.dirty[id] = revision
      state.reflectionEdit = .init(id: id, revision: revision, reflection: workout.reflection)
      return true
    }
    if saved { schedule() }
  }

  func closeReview(_ id: UUID) {
    cancelChatPush()
    enqueue {
      guard self.rewardID == id, !self.storageError else { return }
      self.rewardID = nil
      self.schedule(immediate: true)
    }
  }

  var remindsBeforeCompletion: Bool { !ledger.completeAll }

  func setCompletionReminder(_ enabled: Bool) {
    enqueue { await self.commit { $0.completeAll = !enabled } }
  }

  func selectionLimit(_ request: SelfPickerRequest, count: Int) -> String? {
    if request == .createDay && !canCreateDay { return selfText("dayLimit") }
    let existing = (request == .add || request == .browse) ? active?.exercises.count ?? 0 : 0
    return existing + count > 30 ? selfText("exerciseLimit") : nil
  }

  func acceptSelection(_ ids: [UUID], request: SelfPickerRequest, name: String = "") async {
    if request == .createDay {
      await createDay(ids, name: name.trimmingCharacters(in: .whitespacesAndNewlines))
      return
    }
    if request == .add || (request == .browse && active != nil) {
      var added: UUID?
      await update { workout in
        let moves = selection(ids, excluding: workout.exercises.map(\.id))
        guard let first = moves.first else { return }
        workout.exercises += moves
        workout.expand(first.id)
        workout.resume(at: .now)
        added = first.id
      }
      if let added, !storageError {
        addedMoveID = added
        showWorkout = true
      }
      return
    }
    await begin { _ in
      let moves = selection(ids, excluding: [])
      guard !moves.isEmpty else { return nil }
      if case .backfill(let day) = request {
        guard day < SelfClock.day(.now) else { return nil }
        return SelfWorkout(start: .now, exercises: moves, past: day)
      }
      return SelfWorkout(start: .now, exercises: moves)
    }
  }

  private func selection(_ ids: [UUID], excluding existing: [UUID]) -> [SelfMove] {
    var seen = Set(existing)
    let valid = ids.filter {
      ledger.catalog[$0]?.createdByCoachID == nil && ledger.catalog[$0] != nil
        && seen.insert($0).inserted
    }
    guard valid.count + existing.count <= 30 else { return [] }
    return valid.enumerated().map { index, id in
      SelfMove.repeating(id, previous: latestMoves[id]?.1, collapsed: index > 0)
    }
  }

  private func createDay(_ ids: [UUID], name: String) async {
    await insertDay { ledger in
      let valid = selection(ids, excluding: []).map(\.id)
      guard !valid.isEmpty else { return nil }
      let raw = name.isEmpty ? SelfStats.name(valid.compactMap { ledger.catalog[$0] }) : name
      let limit = SelfStats.nameLimit()
      var title = raw.selfLimited(limit)
      var index = 2
      while ledger.days.contains(where: { $0.name == title }) {
        let suffix = " " + String(index)
        title = raw.selfLimited(limit - suffix.count) + suffix
        index += 1
      }
      return SelfDayDTO(
        id: UUID(), name: title, position: (ledger.days.last?.position ?? -1) + 1,
        exerciseIds: valid)
    }
  }

  func togglePause() async {
    if active?.backfilled == true {
      await returnToWorkout()
      return
    }
    await update { workout in
      if workout.pausedAt == nil { workout.pause(at: .now) } else { workout.resume(at: .now) }
    }
  }

  func returnToWorkout() async {
    await update { $0.resume(at: .now) }
    showWorkout = true
  }

  func play(_ day: SelfDayDTO, past: String? = nil) async {
    if let past, past >= SelfClock.day(.now) { return }
    await begin { state in
      guard let latest = state.playDays.first(where: { $0.id == day.id }) else { return nil }
      return state.workout(day: latest, now: .now, past: past)
    }
  }

  func repeatLast(_ workout: SelfWorkout, past: String? = nil) async {
    if let past, past >= SelfClock.day(.now) { return }
    await begin { state in
      guard
        let latest = state.workout(workout.id)
          ?? state.coached.first(where: { $0.id == workout.id })
      else { return nil }
      return state.repeatWorkout(latest, now: .now, past: past)
    }
  }

  func reopen(_ workout: SelfWorkout) async {
    await begin(resuming: workout.id)
  }
}

extension String {
  func selfLimited(_ count: Int) -> String {
    String(unicodeScalars.filter { $0.value != 0 }.prefix(count))
  }
}

import CoreModels
import Foundation
import Networking

/// The local draft and the outbox advance in a single atomic replacement.
struct SelfLedger: Codable, Sendable {
  struct Slots: Codable, Sendable {
    var catalog = false
    var history = false
    var coached = false
  }
  enum CodingKeys: CodingKey {
    case everSelf, deletedDays
    case slots, mode, available, needsChoice, modePending, days, entries, dirtyDays, dirtyEntries
    case needsRecovery, active, resumedFrom, dirty, deletions, cursor, completeAll, reflectionEdit,
      deferred
  }
  struct ReflectionEdit: Codable, Sendable {
    let id: UUID
    let revision: Int
    let reflection: SelfReflection
  }
  // Saved atomically with the cursor, including across a restart before the PUT returns.
  private struct Remote: Codable, Sendable {
    let revision: Int
    let workout: SelfWorkout?
  }
  private var deferred: [UUID: Remote]?
  var reflectionEdit: ReflectionEdit?
  var slots = Slots()
  var everSelf: Bool?
  var mode = SelfModeDTO.coached {
    didSet { if mode == .independent { everSelf = true } }
  }
  var available = false
  var needsChoice = false
  var modePending = false
  var days: [SelfDayDTO] = []
  var entries: [SelfPRDTO] = []
  var deletedDays: Set<UUID>?
  var dirtyDays: Set<UUID> = []
  var dirtyEntries: Set<UUID> = []
  var catalog: [UUID: Exercise] = [:]
  var workouts: [UUID: SelfWorkout] = [:]
  var coached: [SelfWorkout] = []
  // Optional for manifests saved before the startup flag was introduced.
  var needsRecovery: Bool?
  var active: SelfWorkout?
  var activeID: UUID? { active?.id }
  var resumedFrom: SelfWorkout?
  var dirty: [UUID: Int] = [:]
  var deletions: [UUID: Int] = [:]
  var cursor = 0
  var completeAll = false
  var hasPendingData: Bool { !dirty.isEmpty || !dirtyDays.isEmpty || !dirtyEntries.isEmpty }

  func revision(of id: UUID) -> Int? {
    workout(id)?.revision ?? dirty[id] ?? deletions[id]
  }

  func workout(_ id: UUID) -> SelfWorkout? {
    if activeID == id { return active }
    guard var value = workouts[id] else { return nil }
    if let edit = reflectionEdit, edit.id == id {
      value.revision = edit.revision
      value.reflection = edit.reflection
    }
    return value
  }

  // Keep a single small overlay while typing. Materialize only for a history mutation.
  mutating func foldReflection() {
    guard let edit = reflectionEdit else { return }
    workouts[edit.id] = workout(edit.id)
    reflectionEdit = nil
  }

  var history: [SelfWorkout] {
    let visible = workouts.keys.compactMap { workout($0) }.filter {
      $0.finished != nil || !$0.checked.isEmpty
    }
    return (coached + visible).sorted {
      ($0.day, $0.start) > ($1.day, $1.start)
    }
  }

  mutating func save(_ workout: SelfWorkout) {
    var value = workout
    let prior = max(self.workout(value.id)?.revision ?? 0, dirty[value.id] ?? 0)
    value.revision = max(prior, value.revision, deletions[value.id] ?? 0) + 1
    deletions[value.id] = nil
    if value.finished != nil || workouts[value.id] != nil { foldReflection() }
    if value.finished == nil {
      if workouts[value.id] != nil { workouts[value.id] = nil }
      active = value
    } else {
      workouts[value.id] = value
      if activeID == value.id { active = nil }
    }
    dirty[value.id] = value.revision
  }

  mutating func discard(_ id: UUID) {
    foldReflection()
    if let original = resumedFrom, original.id == id, activeID == id {
      resumedFrom = nil
      if original.finished == nil {
        // Explicitly resumed a remote draft. Restore its open status without claiming it.
        var remote = original
        remote.revision = (active?.revision ?? original.revision) + 1
        active = nil
        workouts[id] = remote
        dirty[id] = remote.revision
      } else {
        save(original)
      }
      return
    }
    if let old = workout(id) {
      // Keep explicit deletes distinguishable from a lost body during disk recovery.
      dirty[id] = old.revision + 1
      deletions[id] = dirty[id]
    }
    if activeID == id { active = nil } else { workouts[id] = nil }
  }

  mutating func merge(_ change: SelfChangeDTO, conflict: Bool = false) {
    let id = change.id
    if dirty[id] == nil, let deleted = deletions[id], change.revision <= deleted { return }
    if !conflict {
      guard change.revision > (workout(id)?.revision ?? 0) else { return }
      if let pending = dirty[id] {
        if change.revision > max(pending, deferred?[id]?.revision ?? 0) {
          if deferred == nil { deferred = [:] }
          deferred?[id] = Remote(revision: change.revision, workout: SelfWorkout(change))
        }
        return
      }
    }
    let incoming = Remote(revision: change.revision, workout: SelfWorkout(change))
    if let newer = deferred?.removeValue(forKey: id), newer.revision > change.revision {
      apply(newer, to: id)
    } else {
      apply(incoming, to: id)
    }
  }

  mutating func recoverMissingBody(_ id: UUID, revision: Int) {
    guard dirty[id] == revision, workout(id) == nil else { return }
    dirty[id] = nil
    deletions[id] = nil
    cursor = 0
  }

  mutating func acknowledge(_ id: UUID, revision: Int) {
    guard dirty[id] == revision else { return }
    dirty[id] = nil
    if workout(id) == nil { deletions[id] = revision }
    if let newer = deferred?.removeValue(forKey: id), newer.revision > revision {
      apply(newer, to: id)
    }
  }

  private mutating func apply(_ change: Remote, to id: UUID) {
    if activeID == id, var current = active {
      current.revision = change.revision
      save(current)
      return
    }
    foldReflection()
    dirty[id] = nil
    deletions[id] = change.workout == nil ? change.revision : nil
    var remote = change.workout
    remote?.retainLocalData(from: workouts[id])
    workouts[id] = remote
  }

  mutating func apply(_ profile: SelfProfileDTO, includeProgress: Bool = true) {
    available = true
    needsChoice = profile.needsChoice
    if !modePending { mode = profile.trainingMode }
    for move in profile.exercises { catalog[move.id] = move }
    guard includeProgress else { return }
    days =
      profile.days.filter { !dirtyDays.contains($0.id) } + days.filter { dirtyDays.contains($0.id) }
    days.sort { $0.position < $1.position }
    entries =
      profile.prEntries.filter { !dirtyEntries.contains($0.id) }
      + entries.filter { dirtyEntries.contains($0.id) }
  }

  func title(_ workout: SelfWorkout) -> String {
    workout.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      ? SelfStats.name(
        workout.exercises.compactMap { catalog[$0.id] },
        number: workouts.count + coached.count + 1) : workout.name
  }

  func previous(_ id: UUID, before workout: SelfWorkout? = nil) -> [(SelfWorkout, SelfMove)] {
    history.compactMap { past in
      if let workout, (past.day, past.start) >= (workout.day, workout.start) { return nil }
      guard let move = past.exercises.first(where: { $0.id == id }), !move.checked.isEmpty else {
        return nil
      }
      return (past, move)
    }
  }

  func moves(_ ids: [UUID], source: SelfWorkout? = nil) -> [SelfMove] {
    var seen = Set<UUID>()
    return ids.filter { seen.insert($0).inserted }.prefix(30).enumerated().map { index, id in
      let last = source?.exercises.first { $0.id == id } ?? previous(id).first?.1
      return SelfMove.repeating(id, previous: last, collapsed: index > 0)
    }
  }

  func workout(day: SelfDayDTO, now: Date, past: String? = nil) -> SelfWorkout {
    let extra = history.first { title($0) == day.name }?.exercises.map(\.id) ?? []
    var result = SelfWorkout(start: now, exercises: moves(day.exerciseIds + extra), past: past)
    result.name = day.name
    return result
  }

  func repeatWorkout(_ workout: SelfWorkout, now: Date, past: String? = nil) -> SelfWorkout {
    let ids = workout.exercises.filter { !$0.checked.isEmpty }.map(\.id)
    var result = SelfWorkout(start: now, exercises: moves(ids, source: workout), past: past)
    result.name = workout.name
    return result
  }
}

extension SelfMove {
  static func repeating(_ id: UUID, previous: SelfMove?, collapsed: Bool) -> SelfMove {
    let sets = previous?.checked.prefix(50).map(\.repeatSet) ?? []
    return SelfMove(id: id, sets: sets.isEmpty ? [SelfSet()] : sets, collapsed: collapsed)
  }
}

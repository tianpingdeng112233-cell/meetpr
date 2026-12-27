import CoreModels
import Foundation
import Networking

/// The local draft and the outbox advance in a single atomic replacement.
struct SelfLedger: Codable, Sendable {
  var mode = SelfModeDTO.coached
  var available = false
  var needsChoice = false
  var modePending = false
  var days: [SelfDayDTO] = []
  var entries: [SelfPRDTO] = []
  var dirtyDays: Set<UUID> = []
  var dirtyEntries: Set<UUID> = []
  var catalog: [UUID: Exercise] = [:]
  var workouts: [UUID: SelfWorkout] = [:]
  var coached: [SelfWorkout] = []
  var activeID: UUID?
  var resumedFrom: SelfWorkout?
  var dirty: [UUID: Int] = [:]
  var cursor = 0
  var completeAll = false
  var active: SelfWorkout? { activeID.flatMap { workouts[$0] } }
  var history: [SelfWorkout] {
    (coached + workouts.values.filter { $0.finished != nil }).sorted {
      ($0.day, $0.start) > ($1.day, $1.start)
    }
  }

  mutating func save(_ workout: SelfWorkout) {
    var value = workout
    let prior = max(workouts[value.id]?.revision ?? 0, dirty[value.id] ?? 0)
    value.revision = max(prior, value.revision) + 1
    workouts[value.id] = value
    if value.finished == nil { activeID = value.id } else if activeID == value.id { activeID = nil }
    dirty[value.id] = value.revision
  }

  mutating func discard(_ id: UUID) {
    if let original = resumedFrom, original.id == id, activeID == id {
      resumedFrom = nil
      save(original)
      return
    }
    if let old = workouts.removeValue(forKey: id) { dirty[id] = old.revision + 1 }
    if activeID == id { activeID = nil }
  }

  mutating func merge(_ change: SelfChangeDTO, conflict: Bool = false) {
    let id = change.id
    if conflict && activeID == id, var workout = workouts[id] {
      workout.revision = change.revision
      save(workout)
      return
    }
    if !conflict && (dirty[id] != nil || (workouts[id]?.revision ?? 0) >= change.revision) {
      return
    }
    dirty[id] = nil
    if resumedFrom?.id == id { resumedFrom = nil }
    if activeID == id { activeID = nil }
    workouts[id] = SelfWorkout(change)
    guard var incoming = workouts[id], incoming.finished == nil else { return }
    guard let current = active else {
      activeID = id
      return
    }
    // Preserve this device's draft. Display completed sets from a concurrent
    // remote session without sending a finish or a deletion to that device.
    if dirty[current.id] == nil && current.start < incoming.start {
      incoming = current
      activeID = id
    }
    incoming.finish(at: incoming.lastTick ?? incoming.start, automatic: true)
    workouts[incoming.id] = incoming.checked.isEmpty ? nil : incoming
  }

  mutating func apply(_ profile: SelfProfileDTO) {
    available = true
    needsChoice = profile.needsChoice
    if !modePending { mode = profile.trainingMode }
    days =
      profile.days.filter { !dirtyDays.contains($0.id) } + days.filter { dirtyDays.contains($0.id) }
    days.sort { $0.position < $1.position }
    entries =
      profile.prEntries.filter { !dirtyEntries.contains($0.id) }
      + entries.filter { dirtyEntries.contains($0.id) }
    for move in profile.exercises { catalog[move.id] = move }
  }

  func title(_ workout: SelfWorkout) -> String {
    workout.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      ? SelfStats.name(
        workout.exercises.compactMap { catalog[$0.id] },
        number: workouts.count + coached.count + (active == nil ? 1 : 0)) : workout.name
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
      let sets = last?.checked.prefix(50).map(\.repeatSet) ?? []
      return SelfMove(id: id, sets: sets.isEmpty ? [SelfSet()] : sets, collapsed: index > 0)
    }
  }

  func workout(day: SelfDayDTO, now: Date, past: String? = nil) -> SelfWorkout {
    let extra = history.first { title($0) == day.name }?.exercises.map(\.id) ?? []
    var result = SelfWorkout(start: now, exercises: moves(day.exerciseIds + extra), past: past)
    // A history-derived display label is not a user-supplied title.
    result.name = days.contains { $0.id == day.id } ? day.name : workouts[day.id]?.name ?? ""
    return result
  }

  func repeatWorkout(_ workout: SelfWorkout, now: Date, past: String? = nil) -> SelfWorkout {
    let ids = workout.exercises.filter { !$0.checked.isEmpty }.map(\.id)
    var result = SelfWorkout(start: now, exercises: moves(ids, source: workout), past: past)
    result.name = workout.name
    return result
  }
}

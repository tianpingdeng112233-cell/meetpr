import Foundation

struct SelfCell: Equatable, Sendable {
  let id: UUID
  let weight: Bool
}

extension SelfWorkout {
  mutating func changeMove(_ id: UUID, change: (inout SelfMove) -> Void) {
    guard let index = exercises.firstIndex(where: { $0.id == id }) else { return }
    change(&exercises[index])
  }

  mutating func expand(_ id: UUID?) {
    for index in exercises.indices { exercises[index].collapsed = exercises[index].id != id }
  }

  mutating func move(_ id: UUID, to target: UUID) {
    guard let from = exercises.firstIndex(where: { $0.id == id }),
      let destination = exercises.firstIndex(where: { $0.id == target }), from != destination
    else { return }
    let item = exercises.remove(at: from)
    exercises.insert(item, at: destination)
  }

  mutating func input(_ text: String, cell: SelfCell) {
    edit(cell.id) { row in
      if cell.weight {
        row.weight = Double(text)
        row.suggested = false
      } else if !text.isEmpty || row.completed == nil {
        row.reps = Int(text)
        row.suggestedReps = false
      }
    }
  }
}

struct SelfVideoTarget: Sendable {
  let student: UUID
  let workout: UUID
  let resumeID: UUID?
  let set: UUID

  init(student: UUID, workout: SelfWorkout, set: UUID) {
    self.student = student
    self.workout = workout.id
    resumeID = workout.resumeIDs?.last
    self.set = set
  }
}

extension SelfTrainStore {
  func withPendingVideos(_ snapshot: SelfWorkout?) -> SelfWorkout? {
    var copy = snapshot
    for (target, identifier) in pendingVideos { copy?.attachVideo(identifier, to: target) }
    return copy
  }

  func finishPendingVideos() {
    guard !pendingVideos.isEmpty else { return }
    undoSource = withPendingVideos(undoSource)
    restore = withPendingVideos(restore)
    unsavedEdit = withPendingVideos(unsavedEdit)
    pendingVideos = []
  }

  func applyPendingVideos(to copy: inout SelfLedger) {
    for (target, identifier) in pendingVideos {
      copy.active?.attachVideo(identifier, to: target)
      copy.resumedFrom?.attachVideo(identifier, to: target)
      copy.workouts[target.workout]?.attachVideo(identifier, to: target)
    }
  }

  func recordVideo(_ identifier: String, for target: SelfVideoTarget) async {
    guard target.student == student, !stopped else { return }
    await transact { state in
      guard state.workout(target.workout) != nil else { return false }
      pendingVideos.append((target, identifier))
      return true
    }
    // A deleted row may survive only in the undo snapshot.
    undoSource?.attachVideo(identifier, to: target)
    restore?.attachVideo(identifier, to: target)
    unsavedEdit?.attachVideo(identifier, to: target)
  }

  func restSeconds(_ id: UUID?) -> Int {
    let accessory = id.flatMap { ledger.catalog[$0]?.mainLiftFamily } == nil
    return accessory ? ring.settings.accessorySeconds : ring.settings.mainSeconds
  }

  func addSet(_ move: SelfMove) async -> SelfCell? {
    var cell: SelfCell?
    await update { workout in
      workout.changeMove(move.id) { latest in
        guard latest.sets.count < 50 else { return }
        let last = latest.sets.last
        let row = SelfSet(
          weight: last?.weight, reps: last?.reps, suggested: true, suggestedReps: true)
        latest.sets.append(row)
        cell = SelfCell(id: row.id, weight: true)
      }
    }
    return storageError ? nil : cell
  }

  func tick(_ row: SelfSet, move: SelfMove, keepChecked: Bool = false) async -> SelfCell? {
    var cell: SelfCell?
    await update { workout in
      guard
        let current = workout.exercises.first(where: { $0.id == move.id })?
          .sets.first(where: { $0.id == row.id })
      else { return }
      guard current.reps != nil else {
        cell = SelfCell(id: current.id, weight: false)
        return
      }
      ring.refreshSettings()
      workout.check(row.id, at: .now, rest: restSeconds(move.id), keepChecked: keepChecked)
    }
    return cell
  }
}

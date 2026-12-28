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

extension SelfTrainStore {
  func recordVideo(_ identifier: String, for setID: UUID) async {
    await update { workout in
      workout.edit(setID) { $0.videoAssetID = identifier }
    }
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

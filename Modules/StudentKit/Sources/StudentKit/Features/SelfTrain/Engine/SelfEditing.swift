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
  func restSeconds(_ id: UUID?) -> Int {
    let accessory = id.flatMap { ledger.catalog[$0]?.mainLiftFamily } == nil
    return accessory ? ring.settings.accessorySeconds : ring.settings.mainSeconds
  }

  func addSet(_ move: SelfMove) async -> SelfCell? {
    guard move.sets.count < 50 else { return nil }
    let last = move.sets.last
    let row = SelfSet(weight: last?.weight, reps: last?.reps, suggested: true, suggestedReps: true)
    await update { $0.changeMove(move.id) { $0.sets.append(row) } }
    return SelfCell(id: row.id, weight: true)
  }

  func tick(_ row: SelfSet, move: SelfMove, keepChecked: Bool = false) async -> SelfCell? {
    guard
      let current = editingWorkout?.exercises.first(where: { $0.id == move.id })?
        .sets.first(where: { $0.id == row.id })
    else { return nil }
    guard current.reps != nil else {
      return SelfCell(id: current.id, weight: false)
    }
    let duration = restSeconds(move.id)
    await update { $0.check(row.id, at: .now, rest: duration, keepChecked: keepChecked) }
    return nil
  }
}

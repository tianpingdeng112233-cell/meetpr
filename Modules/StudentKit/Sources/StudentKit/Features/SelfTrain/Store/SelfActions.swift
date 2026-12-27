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
  func selectionLimit(_ request: SelfPickerRequest, count: Int) -> String? {
    if request == .createDay && !canCreateDay { return selfText("dayLimit") }
    let existing = (request == .add || request == .browse) ? active?.exercises.count ?? 0 : 0
    return existing + count > 30 ? selfText("exerciseLimit") : nil
  }

  func acceptSelection(_ ids: [UUID], request: SelfPickerRequest, name: String = "") async {
    var seen = Set<UUID>()
    if request == .add || request == .browse { seen = Set(active?.exercises.map(\.id) ?? []) }
    let valid = ids.filter {
      ledger.catalog[$0]?.createdByCoachID == nil && ledger.catalog[$0] != nil
        && seen.insert($0).inserted
    }
    guard let first = valid.first, selectionLimit(request, count: valid.count) == nil else {
      return
    }
    if request == .createDay {
      await createDay(valid, name: name.trimmingCharacters(in: .whitespacesAndNewlines))
      return
    }
    let moves = valid.enumerated().map { index, id in
      SelfMove.repeating(id, previous: latestMoves[id]?.1, collapsed: index > 0)
    }
    if request == .add || (request == .browse && active != nil) {
      guard active != nil else { return }
      await update { workout in
        workout.exercises += moves
        workout.expand(first)
        workout.resume(at: .now)
      }
      if !storageError {
        addedMoveID = first
        showWorkout = true
      }
    } else if case .backfill(let day) = request {
      guard day < SelfClock.day(.now) else { return }
      await start(SelfWorkout(start: .now, exercises: moves, past: day))
    } else {
      await start(SelfWorkout(start: .now, exercises: moves))
    }
  }

  private func createDay(_ valid: [UUID], name: String) async {
    let raw = name.isEmpty ? SelfStats.name(valid.compactMap { ledger.catalog[$0] }) : name
    let limit = SelfStats.nameLimit()
    var title = raw.selfLimited(limit)
    var index = 2
    while ledger.days.contains(where: { $0.name == title }) {
      let suffix = " " + String(index)
      title = raw.selfLimited(limit - suffix.count) + suffix
      index += 1
    }
    await setDay(
      SelfDayDTO(
        id: UUID(), name: title, position: (ledger.days.last?.position ?? -1) + 1,
        exerciseIds: valid))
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
    await start(ledger.workout(day: day, now: .now, past: past))
  }

  func repeatLast(_ workout: SelfWorkout, past: String? = nil) async {
    if let past, past >= SelfClock.day(.now) { return }
    await start(ledger.repeatWorkout(workout, now: .now, past: past))
  }

  func reopen(_ workout: SelfWorkout) async {
    guard workout.day == SelfClock.day(.now), !workout.coached else { return }
    var current = workout
    current.reopen(at: .now)
    await start(current, resuming: workout)
  }
}

extension String {
  func selfLimited(_ count: Int) -> String {
    String(unicodeScalars.filter { $0.value != 0 }.prefix(count))
  }
}

import Foundation
import Networking

enum SelfPickerRequest {
  case start, browse
  case backfill(String)
  case add(Set<UUID>)
  case createDay
}

extension SelfTrainStore {
  func acceptSelection(_ ids: [UUID], request: SelfPickerRequest, name: String = "") {
    let valid = ids.filter {
      ledger.catalog[$0]?.createdByCoachID == nil && ledger.catalog[$0] != nil
    }
    guard !valid.isEmpty else { return }
    let moves = ledger.moves(valid)
    switch request {
    case .backfill(let day):
      guard day < SelfClock.day(.now) else { return }
      start(SelfWorkout(start: .now, exercises: moves, past: day))
    case .start, .browse: start(SelfWorkout(start: .now, exercises: moves))
    case .add:
      update { workout in
        let existing = Set(workout.exercises.map(\.id))
        workout.exercises += moves.filter { !existing.contains($0.id) }.prefix(
          max(0, 30 - existing.count))
      }
    case .createDay:
      let raw = name.isEmpty ? SelfStats.name(valid.compactMap { ledger.catalog[$0] }) : name
      var title = raw.selfLimited(12)
      var index = 2
      while ledger.days.contains(where: { $0.name == title }) {
        let suffix = " " + String(index)
        title = raw.selfLimited(12 - suffix.count) + suffix
        index += 1
      }
      setDay(
        SelfDayDTO(
          id: UUID(), name: title, position: (ledger.days.last?.position ?? -1) + 1,
          exerciseIds: moves.map(\.id)))
    }
  }

  func togglePause() {
    if active?.backfilled == true {
      returnToWorkout()
      return
    }
    update { workout in
      if workout.pausedAt == nil { workout.pause(at: .now) } else { workout.resume(at: .now) }
    }
  }

  func returnToWorkout() {
    update { $0.resume(at: .now) }
    showWorkout = true
  }

  func play(_ day: SelfDayDTO, past: String? = nil) {
    if let past, past >= SelfClock.day(.now) { return }
    start(ledger.workout(day: day, now: .now, past: past))
  }

  func repeatLast(_ workout: SelfWorkout, past: String? = nil) {
    if let past, past >= SelfClock.day(.now) { return }
    start(ledger.repeatWorkout(workout, now: .now, past: past))
  }

  func reopen(_ workout: SelfWorkout) {
    guard workout.day == SelfClock.day(.now), !workout.coached else { return }
    var current = workout
    current.reopen(at: .now)
    start(current, resuming: workout)
  }
}

extension String {
  func selfLimited(_ count: Int) -> String {
    String(unicodeScalars.filter { $0.value != 0 }.prefix(count))
  }
}

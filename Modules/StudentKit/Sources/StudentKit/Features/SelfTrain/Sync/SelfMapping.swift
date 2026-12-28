import Foundation
import Networking

extension SelfMove {
  init(_ move: SelfExerciseDTO) {
    self.init(
      id: move.exerciseId,
      sets: move.sets.map {
        SelfSet(
          weight: $0.weightKg, reps: $0.reps, rpe: $0.rpe, warmup: $0.isWarmup,
          completed: $0.completedAt)
      }, note: move.note ?? "")
  }
}

extension SelfWorkout {
  init?(_ change: SelfChangeDTO) {
    guard let body = change.workout else { return nil }
    self.init(
      start: body.startedAt,
      exercises: body.exercises.map(SelfMove.init))
    id = change.id
    revision = change.revision
    day = body.workoutDate
    name = body.name ?? ""
    backfilled = body.backfilled
    previousPause = Double(body.pausedSeconds)
    finished = body.finishedAt
    ended = body.endedAt
    if let text = body.reflection {
      reflection = SelfReflection(
        goal: text.goal ?? "", achieved: text.achieved ?? "", improve: text.improve ?? "")
    }
  }

  var payload: SelfWorkoutDTO {
    let text = SelfReflectionDTO(
      goal: reflection.goal.nonempty,
      achieved: reflection.achieved.nonempty, improve: reflection.improve.nonempty)
    return SelfWorkoutDTO(
      revision: revision, workoutDate: day,
      name: name.trimmingCharacters(in: .whitespacesAndNewlines).selfLimited(
        SelfStats.nameLimit(.english)
      ).nonempty,
      startedAt: start,
      finishedAt: finished, endedAt: ended,
      pausedSeconds: Int(paused(until: ended ?? .distantFuture)),
      backfilled: backfilled, reflection: reflection == SelfReflection() ? nil : text,
      exercises: exercises.compactMap { move in
        let rows = move.checked.compactMap { row -> SelfSetDTO? in
          guard let tick = row.completed, let reps = row.reps else { return nil }
          return SelfSetDTO(
            isWarmup: row.warmup, weightKg: row.weight, reps: reps,
            rpe: row.rpe, failed: row.failed, completedAt: tick)
        }
        guard !rows.isEmpty else { return nil }
        return SelfExerciseDTO(exerciseId: move.id, note: move.note.nonempty, sets: rows)
      })
  }

  static func coachedHistory(_ response: SelfHistoryDTO) -> [SelfWorkout] {
    let valid = response.logs.filter {
      ($0.completed || $0.failed) && !$0.assumed && $0.filledBy != "system"
    }
    return Dictionary(grouping: valid, by: \.loggedDate).compactMap { key, logs in
      let ordered = logs.sorted { $0.loggedAt < $1.loggedAt }
      guard let first = ordered.first else { return nil }
      var workout = SelfWorkout(start: first.loggedAt, exercises: [])
      workout.day = key
      workout.coached = true
      workout.id = first.id
      workout.finished = ordered.last?.loggedAt
      workout.ended = workout.finished
      for log in ordered {
        let row = SelfSet(
          id: log.id, weight: log.weightKg.flatMap(Double.init),
          reps: log.failed ? 0 : log.reps, rpe: log.rpe.flatMap(Double.init),
          warmup: log.isWarmup, completed: log.loggedAt)
        if let index = workout.exercises.firstIndex(where: { $0.id == log.exerciseId }) {
          workout.exercises[index].sets.append(row)
        } else {
          workout.exercises.append(SelfMove(id: log.exerciseId, sets: [row]))
        }
      }
      return workout
    }
  }
}

extension String {
  fileprivate var nonempty: String? { isEmpty ? nil : self }
}

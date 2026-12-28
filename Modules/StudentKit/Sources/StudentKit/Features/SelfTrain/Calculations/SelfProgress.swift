import CoreModels
import Foundation
import Networking

extension SelfLedger {
  func timeline(_ lift: LiftFamily) -> [SelfRecord] {
    let ids = catalog.values.filter { SelfRecord.lift($0) == lift }.map(\.id)
    let manual = entries.filter { $0.lift == lift }.map {
      SelfRecord(
        timestamp: $0.recordedAt, weight: $0.weightKg, manual: true, recordedDay: $0.entryDate)
    }
    return manual + history.flatMap { workout in ids.flatMap { workout.records(for: $0) } }
  }

  func records(_ lift: LiftFamily) -> [SelfRecord] {
    SelfRecord.replay(timeline(lift))
  }

  func personalBest(_ move: SelfMove, in workout: SelfWorkout) -> Double? {
    guard let exercise = catalog[move.id], exercise.mainLiftFamily != nil else { return nil }
    let lift = SelfRecord.lift(exercise)
    // Stances share one record, so a sumo pull is measured against the conventional best.
    let ids =
      lift.map { lift in catalog.values.filter { SelfRecord.lift($0) == lift }.map(\.id) }
      ?? [move.id]
    let previous = history.filter { $0.id != workout.id }.flatMap { past in
      ids.flatMap { past.records(for: $0) }
    }
    // Another stance in this workout can already hold the record, but never starts one.
    let others = ids.filter { $0 != move.id }.flatMap { workout.records(for: $0) }
    let edits = entries.filter { $0.lift == lift }.map {
      SelfRecord(timestamp: $0.recordedAt, weight: $0.weightKg, manual: true)
    }
    let baseline = (previous + edits).sorted { $0.timestamp < $1.timestamp }
    var index = 0
    var current: Double?
    var award: Double?
    for row in workout.records(for: move.id).sorted(by: { $0.timestamp < $1.timestamp }) {
      while index < baseline.count, baseline[index].timestamp <= row.timestamp {
        let event = baseline[index]
        current = event.manual ? event.value : max(current ?? 0, event.weight)
        index += 1
      }
      // The first workout alone does not establish a prior personal best to beat.
      if let threshold = current, row.weight > threshold,
        !others.contains(where: { $0.timestamp <= row.timestamp && $0.weight >= row.weight })
      {
        award = max(award ?? 0, row.weight)
        current = row.weight
      }
    }
    return award
  }

  func estimates(history: [SelfWorkout]? = nil) -> SelfEstimates {
    var series = SelfEstimates()
    struct Estimate {
      let time: Date
      let day: String
      let lift: LiftFamily
      let value: Double
    }
    var events: [Estimate] = []
    for workout in (history ?? self.history).reversed() {
      for move in workout.exercises {
        guard let exercise = catalog[move.id],
          let family = SelfRecord.lift(exercise)
        else { continue }
        for row in move.working {
          if let value = SelfEstimates.estimate(row, family: family) {
            events.append(
              Estimate(time: workout.recordTime(row), day: workout.day, lift: family, value: value))
          }
        }
      }
    }
    for event in events.sorted(by: { $0.time < $1.time }) {
      series.add(event.value, for: event.lift, on: event.day)
    }
    return series
  }

  func weekCount(through day: String) -> Int {
    let first = SelfClock.monday(day)
    return history.filter { $0.day >= first && $0.day <= day }.count
  }

  func csvRows() -> [String] {
    let sessions = Array(workouts.values) + [active].compactMap { $0 }
    return sessions.sorted { $0.start < $1.start }.flatMap { workout in
      workout.exercises.flatMap { move -> [String] in
        let exercise = catalog[move.id]
        return move.checked.enumerated().map { index, row in
          let fields: [String] = [
            workout.day, exercise?.name ?? move.id.uuidString,
            exercise?.nameEn ?? "", String(index), row.weight.map(selfNumber) ?? "",
            String(row.reps ?? 0), row.rpe.map(selfNumber) ?? "", "true", String(row.failed),
            "true",
          ]
          return fields.map(TrainingLogCSVExporter.escape).joined(separator: ",")
        }
      }
    }
  }
}

extension SelfTrainStore {
  func record(_ lift: LiftFamily, weight: Double?, now: Date = .now) async {
    await commit { state in
      let day = SelfClock.day(now)
      let last = state.entries.filter { $0.lift == lift && $0.entryDate == day }.max {
        $0.recordedAt < $1.recordedAt
      }
      let reuse = last.flatMap { entry in
        let sessions = state.history + [state.active].compactMap { $0 }
        let intervening = sessions.contains { workout in
          guard workout.day == day else { return false }
          return workout.checked.contains { row in
            let time = workout.recordTime(row)
            return time > entry.recordedAt && time <= now
          }
        }
        return intervening ? nil : entry.id
      }
      let entry = SelfPRDTO(
        id: reuse ?? UUID(), lift: lift, entryDate: day,
        weightKg: (min(999, max(0, weight ?? 0)) * 100).rounded() / 100, recordedAt: now)
      state.entries.removeAll { $0.id == entry.id }
      state.entries.append(entry)
      state.dirtyEntries.insert(entry.id)
    }
    schedule()
  }

  var canCreateDay: Bool { ledger.days.count < 50 }

  func setDay(_ day: SelfDayDTO) async {
    await insertDay { _ in day }
  }

  func insertDay(_ create: (SelfLedger) -> SelfDayDTO?) async {
    let saved = await transact { state in
      guard state.days.count < 50 else { return false }
      guard let day = create(state) else { return false }
      guard !state.days.contains(where: { $0.id == day.id }) else { return false }
      state.deletedDays?.remove(day.id)
      state.days.append(day)
      state.days.sort { $0.position < $1.position }
      state.dirtyDays.insert(day.id)
      return true
    }
    if saved { schedule() }
  }
}

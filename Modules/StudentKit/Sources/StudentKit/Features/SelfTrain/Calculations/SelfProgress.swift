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
    let ids = Set(
      lift.map { lift in catalog.values.filter { SelfRecord.lift($0) == lift }.map(\.id) }
        ?? [move.id])
    let past =
      history.filter { $0.id != workout.id }.flatMap { past in
        ids.flatMap { past.records(for: $0) }
      }
      + entries.filter { $0.lift == lift }.map {
        SelfRecord(timestamp: $0.recordedAt, weight: $0.weightKg, manual: true)
      }
    // One timeline for every stance. Ties follow the tick, then the order on the page.
    struct Event {
      let record: SelfRecord
      var tick = Date.distantPast
      var own: Bool?
    }
    let now = workout.exercises.filter { ids.contains($0.id) }.flatMap { current in
      current.working.compactMap { row in
        workout.record(row).map {
          Event(record: $0, tick: row.completed ?? .distantPast, own: current.id == move.id)
        }
      }
    }
    let events = (past.map { Event(record: $0) } + now).enumerated().sorted {
      ($0.element.record.timestamp, $0.element.tick, $0.offset)
        < ($1.element.record.timestamp, $1.element.tick, $1.offset)
    }
    var current = 0.0
    var established = false
    var award: Double?
    for (_, event) in events {
      let weight = event.record.weight
      if event.record.manual {
        current = weight
        established = weight > 0
        continue
      }
      // This workout alone does not establish a record to beat.
      if event.own == true, established, weight > current { award = max(award ?? 0, weight) }
      current = max(current, weight)
      if event.own == nil { established = true }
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

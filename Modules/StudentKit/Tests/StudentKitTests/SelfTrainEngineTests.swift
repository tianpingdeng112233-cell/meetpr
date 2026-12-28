import Foundation
import Testing

@testable import StudentKit

struct SelfTrainEngineTests {
  @Test func midnightBelongsToPreviousTrainingDay() throws {
    let instant = try Date("2026-12-28T03:59:00Z", strategy: .iso8601)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    #expect(SelfClock.day(instant, calendar: calendar) == "2026-12-27")
  }
}
extension SelfTrainEngineTests {
  @Test func pauseRestResumeAndCorrectCheckedSet() throws {
    let start = Date(timeIntervalSince1970: 1000)
    let row = SelfSet(weight: 90, reps: 3)
    var workout = SelfWorkout(start: start, exercises: [SelfMove(id: UUID(), sets: [row])])
    workout.check(row.id, at: start, rest: 180)
    workout.pause(at: start + 30)
    workout = try JSONDecoder().decode(SelfWorkout.self, from: JSONEncoder().encode(workout))
    #expect(workout.elapsed(at: start + 300) == 30)
    workout.resume(at: start + 300)
    #expect(workout.rest?.end == start + 450)
    workout.edit(row.id) { $0.reps = 0 }
    #expect(workout.checked.first?.failed == true)
    workout.check(row.id, at: start + 310, rest: 180)
    #expect(workout.rest == nil)
    #expect(workout.checked.isEmpty)
  }
}
extension SelfTrainEngineTests {
  @Test func fillOnlyActiveColumnAndKeepChecked() {
    let source = SelfSet(weight: 100, reps: 4, rpe: 8)
    let checked = SelfSet(weight: 120, reps: 2, completed: .now)
    let warm = SelfSet(weight: 40, reps: 3, warmup: true)
    let other = SelfSet(weight: 90, reps: 6)
    var workout = SelfWorkout(
      start: .now, exercises: [SelfMove(id: UUID(), sets: [source, checked, warm, other])])
    workout.fill(from: source.id, up: false, weight: true)
    #expect(workout.sets.last?.weight == 100)
    #expect(workout.sets.last?.reps == 6)
    #expect(workout.checked == [checked])
    #expect(workout.sets[2] == warm)
  }
  @Test func completionIsAtomicAndReopeningKeepsDrafts() {
    let start = Date.now
    let missing = SelfSet(weight: 85)
    var workout = SelfWorkout(
      start: start, exercises: [SelfMove(id: UUID(), sets: [SelfSet(), SelfSet(reps: 5), missing])])
    #expect(workout.complete(at: start + 12, all: false) == .confirm(3))
    #expect(workout.complete(at: start + 12, all: true) == .needsReps(missing.id))
    #expect(workout.checked.isEmpty)
    workout.edit(missing.id) { $0.reps = 0 }
    #expect(workout.complete(at: start + 60, all: true) == .ready(2))
    #expect(workout.payload.exercises.first?.sets.count == 2)
    workout.reopen(at: start + 3600)
    #expect(workout.elapsed(at: start + 3660) == 120)
    #expect(workout.sets.count == 3)
  }
}
extension SelfTrainEngineTests {
  @MainActor @Test func albumUsesOnlyBadgedOutputAndRemovesTemporaryFiles() async throws {
    let output = URL.temporaryDirectory.appending(path: UUID().uuidString)
    for identifier in ["asset/L0/001", nil] {
      let saved = await SelfAlbum.save(
        export: {
          try Data([1]).write(to: output)
          return output
        },
        write: { file in
          #expect(file == output)
          return identifier
        })
      #expect(saved == identifier)
      #expect(!FileManager.default.fileExists(atPath: output.path))
    }
    let result = await SelfAlbum.save(
      export: { throw CocoaError(.fileWriteUnknown) },
      write: { _ in
        Issue.record("Unbadged export")
        return "unexpected"
      })
    #expect(result == nil)
  }
}

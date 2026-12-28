import CoreModels
import Foundation
import Networking
import Testing

@testable import StudentKit

struct SelfTrainContractTests {
  typealias Object = [String: Any]
  func sample(_ key: String, _ field: String = "response") throws -> Data {
    let samples = try #require(
      JSONSerialization.jsonObject(with: selfSample("contract-samples")) as? [String: Object])
    return try JSONSerialization.data(withJSONObject: try #require(samples[key]?[field]))
  }
  @Test func stateAndDefaults() throws {
    let codec = MeetPRCodec.decoder
    let fresh = try codec.decode(SelfProfileDTO.self, from: sample("newStudent"))
    #expect(fresh.needsChoice)
    let old = try codec.decode(SelfProfileDTO.self, from: sample("oldStudent"))
    #expect(!old.needsChoice)
    let mode = try codec.decode(SelfProfileDTO.self, from: sample("mode"))
    #expect(mode.days.map(\.exerciseIds.count) == [2, 1])
    let edited = try codec.decode(SelfProfileDTO.self, from: sample("editedState"))
    #expect(edited.prEntries.first?.weightKg == 182.5)
  }

  @Test func strictWorkoutAndConflict() throws {
    let codec = MeetPRCodec.decoder
    let workouts = try codec.decode(SelfPageDTO.self, from: sample("twoWorkouts"))
    #expect(workouts.workouts.count == 2)
    for (change, key) in zip(workouts.workouts, ["morning", "evening"]) {
      var workout = try #require(SelfWorkout(change))
      workout.exercises.append(SelfMove(id: UUID()))
      let encoded = try MeetPRCodec.encoder.encode(workout.payload)
      let result = try #require(JSONSerialization.jsonObject(with: encoded) as? NSDictionary)
      let expected = try #require(
        JSONSerialization.jsonObject(with: sample(key, "request")) as? NSDictionary)
      #expect(result == expected)
    }
    let stale = try codec.decode(SelfConflictDTO.self, from: sample("stale"))
    #expect(stale.current.revision == 7)
    let page = try codec.decode(SelfPageDTO.self, from: sample("tombstone"))
    #expect(page.workouts.first?.deleted == true)
  }
}
extension SelfTrainContractTests {
  @Test func coachedHistoryGroupsOnlyRealCompletions() throws {
    let move = UUID()
    let logs: [Object] = (0...4).map { index in
      [
        "id": UUID().uuidString, "exercise_id": move.uuidString, "logged_date": "2026-12-27",
        "logged_at": "2026-12-27T10:00:0\(index).000Z", "completed": index == 0 || index > 2,
        "failed": index == 1,
        "assumed": index == 3, "filled_by": index == 4 ? "system" : "student",
        "is_warmup": index == 0, "weight_kg": "89.50", "rpe": "7.5", "reps": 5,
      ]
    }
    let data = try JSONSerialization.data(withJSONObject: ["logs": logs])
    let response = try MeetPRCodec.decoder.decode(SelfHistoryDTO.self, from: data)
    let history = SelfWorkout.coachedHistory(response)
    #expect(history.count == 1)
    let item = try #require(history.first)
    #expect(item.coached && item.minutes == nil && item.name.isEmpty)
    #expect(item.sets.count == 2)
    #expect(item.sets.first?.warmup == true)
    #expect(item.sets.last?.failed == true)
    let repeatDay = SelfLedger().repeatWorkout(item, now: .now)
    #expect(repeatDay.sets.first?.rpe == nil)
    #expect(repeatDay.sets.last?.reps == nil)
    #expect(repeatDay.sets.last?.weight == 89.5)
  }
}

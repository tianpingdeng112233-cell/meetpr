import CoreModels
import Foundation
import Testing

@testable import StudentKit

func selfSample(_ file: String) throws -> Data {
  let root = URL(filePath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
  return try Data(contentsOf: root.appending(path: "specs/140-self-train/" + file + ".json"))
}

struct SelfTrainVectorTests {
  typealias Object = [String: Any]
  let data: Object
  init() throws {
    data = try #require(JSONSerialization.jsonObject(with: selfSample("vectors")) as? Object)
  }
  func rows(_ key: String) throws -> [Object] { try #require(data[key] as? [Object]) }
  func local(_ value: Any?) throws -> Date {
    try Date(
      try #require(value as? String) + ":00",
      strategy: Date.ISO8601FormatStyle(timeZone: .current).year().month().day().time(
        includingFractionalSeconds: false))
  }
  @Test func datesAndDuration() throws {
    for pair in try #require(data["workoutDate"] as? [[String]]) {
      #expect(SelfClock.day(try local(pair[0])) == pair[1])
    }
    for item in try rows("autoFinish") {
      let row = SelfSet(reps: 5, completed: try local(item["lastTick"]))
      let workout = SelfWorkout(
        start: try local(item["start"]), exercises: [SelfMove(id: UUID(), sets: [row])])
      let now = try local(item["now"])
      #expect(workout.shouldClose(at: now) == item["finish"] as? Bool)
    }
    for item in try rows("duration") {
      let start = Date(timeIntervalSince1970: try #require(item["start"] as? Double))
      let row = SelfSet(reps: 5, completed: start + (try #require(item["lastTick"] as? Double)))
      var workout = SelfWorkout(start: start, exercises: [SelfMove(id: UUID(), sets: [row])])
      workout.previousPause = try #require(item["paused"] as? Double)
      workout.finish(at: start + (try #require(item["finish"] as? Double)))
      #expect(workout.minutes == item["minutes"] as? Int)
    }
    for item in try rows("weekStreak") {
      let days = try #require(item["dates"] as? [String])
      let today = try #require(item["today"] as? String)
      #expect(SelfClock.streak(days, today: today) == item["weeks"] as? Int)
    }
  }
}
extension SelfTrainVectorTests {
  @Test func summariesNamesAndVolume() throws {
    let fixture = try #require(data["exercises"] as? [String: Object])
    let exercises = fixture.mapValues { item in
      Exercise(
        id: UUID(), name: item["zh"] as? String ?? "",
        exerciseType: ExerciseType(rawValue: item["type"] as? String ?? "") ?? .accessory,
        mainLiftFamily: LiftFamily(rawValue: item["family"] as? String ?? ""),
        isCompetitionLift: item["comp"] as? Bool == true,
        muscleGroups: [MuscleGroup(rawValue: item["primary"] as? String ?? "") ?? .back],
        equipment: [], createdAt: .now)
    }
    for item in try rows("autoName") {
      let moves = try #require(item["ids"] as? [String]).compactMap { exercises[$0] }
      #expect(SelfStats.name(moves, language: .simplifiedChinese) == item["zh"] as? String)
    }
    for item in try rows("setSummary") {
      let sets = try #require(item["sets"] as? [[Any]]).map {
        SelfSet(weight: $0[0] as? Double, reps: $0[1] as? Int, completed: .now)
      }
      #expect(SelfStats.summary(sets, language: .simplifiedChinese) == item["zh"] as? String)
    }
    let volume = try #require(data["volume"] as? Object)
    let stats = SelfStats(
      try #require(volume["sets"] as? [Object]).map {
        SelfSet(
          weight: $0["w"] as? Double, reps: $0["r"] as? Int, warmup: $0["warmup"] as? Bool == true,
          completed: .now)
      })
    #expect(stats.volume == volume["volume"] as? Double)
    #expect(stats.count == volume["setCount"] as? Int)
    #expect(stats.reps == volume["reps"] as? Int)
    #expect(stats.failed == volume["failed"] as? Int)
  }
}
extension SelfTrainVectorTests {
  @Test func prReplay() throws {
    for item in try rows("pr") {
      let events = try #require(item["events"] as? [Object]).map { event in
        let stamp = try Date(try #require(event["at"] as? String), strategy: .iso8601)
        let weight = try #require((event["manual"] ?? event["record"]) as? Double)
        return SelfRecord(timestamp: stamp, weight: weight, manual: event["manual"] != nil)
      }
      let points = SelfRecord.replay(events.reversed())
      let expected = try #require(item["points"] as? [[Any]])
      #expect(points.count == expected.count)
      for (point, pair) in zip(points, expected) {
        #expect(point.day == pair[0] as? String)
        #expect(point.value == pair[1] as? Double)
      }
      #expect(points.last?.value == item["current"] as? Double)
    }
  }

  @Test func estimatesAndRollingWindow() throws {
    for item in try rows("e1rmSet") {
      let family = try #require(LiftFamily(rawValue: item["family"] as? String ?? ""))
      let row = SelfSet(
        weight: item["weight"] as? Double, reps: item["reps"] as? Int,
        rpe: item["rpe"] as? Double, completed: .now)
      let result = SelfEstimates.estimate(row, family: family)
      #expect(result.map { ($0 * 100).rounded() / 100 } == item["value"] as? Double)
    }
    let daily = try #require(data["e1rmDay"] as? Object)
    var series = SelfEstimates()
    for (key, pairs) in try #require(daily["points"] as? [String: [[Any]]]) {
      let lift = try #require(LiftFamily(rawValue: key))
      for pair in pairs {
        series.add(
          try #require(pair[1] as? Double), for: lift, on: try #require(pair[0] as? String))
      }
    }
    for item in try #require(daily["expect"] as? [Object]) {
      let day = try #require(item["date"] as? String)
      for lift in LiftFamily.allCases {
        #expect(series.best(lift, on: day) == item[lift.rawValue] as? Double)
      }
      #expect(series.total(on: day) == item["total"] as? Double)
    }
  }
}

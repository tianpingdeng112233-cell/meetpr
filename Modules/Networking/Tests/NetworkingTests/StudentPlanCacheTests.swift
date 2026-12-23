import CoreModels
import Foundation
import Testing

@testable import Networking

@Test func studentPlanCacheInvalidatesPreSequenceProjectionFiles() async throws {
  let directory = FileManager.default.temporaryDirectory
    .appending(path: "StudentPlanCacheTests-\(UUID().uuidString)", directoryHint: .isDirectory)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }

  let studentID = UUID()
  let plan = StudentPlanView(
    cycleID: UUID(),
    weekIndex: 1,
    startDate: Date(timeIntervalSince1970: 1_777_248_000),
    days: []
  )
  let legacyURL = directory.appending(path: "student-\(studentID.uuidString)-plan-v2.json")
  try MeetPRCodec.encoder.encode(plan).write(to: legacyURL)

  let cache = StudentPlanCache(directory: directory)

  #expect(await cache.loadPlan(studentID: studentID) == nil)

  try await cache.save(plan: plan, studentID: studentID)

  #expect(await cache.loadPlan(studentID: studentID) == plan)
  #expect(
    FileManager.default.fileExists(
      atPath:
        directory
        .appending(path: "student-\(studentID.uuidString)-plan-v3.json")
        .path
    )
  )
}

@Test func studentPlanCacheRoundTripsCompletionForOfflineCursor() async throws {
  let directory = FileManager.default.temporaryDirectory
    .appending(path: "StudentPlanCacheV3Tests-\(UUID().uuidString)", directoryHint: .isDirectory)
  defer { try? FileManager.default.removeItem(at: directory) }
  let studentID = UUID()
  let completedAt = Date(timeIntervalSince1970: 1_900_000_000)
  let first = StudentPlanDay(
    id: UUID(), weekNumber: 1, dayOfWeek: 1, date: completedAt,
    completedAt: completedAt, completionSource: "auto", exercises: []
  )
  let second = StudentPlanDay(
    id: UUID(), weekNumber: 1, dayOfWeek: 2, date: completedAt, exercises: []
  )
  let plan = StudentPlanView(
    cycleID: UUID(), weekIndex: 1, startDate: completedAt,
    publishedAt: completedAt, days: [first, second]
  )
  let cache = StudentPlanCache(directory: directory)

  try await cache.save(plan: plan, studentID: studentID)
  let restored = try #require(await cache.loadPlan(studentID: studentID))

  #expect(restored.publishedAt == completedAt)
  #expect(StudentPlanSequence.cursorDay(in: restored)?.id == second.id)
}

@Test func studentPlanCacheRoundTripsNewIntensityPayload() async throws {
  let directory = FileManager.default.temporaryDirectory
    .appending(
      path: "StudentPlanIntensityCacheTests-\(UUID().uuidString)",
      directoryHint: .isDirectory
    )
  defer { try? FileManager.default.removeItem(at: directory) }
  let studentID = UUID()
  let date = Date(timeIntervalSince1970: 1_900_000_000)
  let exercise = Exercise(
    id: UUID(),
    name: "深蹲",
    exerciseType: .mainLift,
    isCompetitionLift: true,
    muscleGroups: [.quad],
    equipment: [.barbell],
    createdAt: date
  )
  let prescribed = PrescribedSet(
    id: UUID(),
    setIndex: 0,
    intensity: .percentage(60),
    percentageAnchor: .e1RM,
    loadMode: .percentage,
    reps: 5
  )
  let planExercise = StudentPlanExercise(
    id: UUID(), exercise: exercise, sequenceIndex: 0, prescribedSets: [prescribed])
  let plan = StudentPlanView(
    cycleID: UUID(), weekIndex: 1, startDate: date,
    days: [StudentPlanDay(id: UUID(), date: date, exercises: [planExercise])]
  )
  let cache = StudentPlanCache(directory: directory)

  try await cache.save(plan: plan, studentID: studentID)
  let restored = try #require(await cache.loadPlan(studentID: studentID))

  #expect(restored == plan)
  let restoredSet = restored.days[0].exercises[0].prescribedSets[0]
  #expect(restoredSet.weightKg == nil)
  #expect(restoredSet.intensity == .percentage(60))
  #expect(restoredSet.percentageAnchor == .e1RM)
  #expect(restoredSet.loadMode == .percentage)
}

@Test func studentPlanCacheDefaultsMissingPercentageAnchorToRegisteredOneRM() throws {
  let set = PrescribedSet(
    id: UUID(),
    setIndex: 0,
    intensity: .percentage(60),
    percentageAnchor: .e1RM,
    loadMode: .percentage,
    reps: 5
  )
  let encoded = try MeetPRCodec.encoder.encode(set)
  var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
  object.removeValue(forKey: "percentage_anchor")
  let oldCache = try JSONSerialization.data(withJSONObject: object)

  let restored = try MeetPRCodec.decoder.decode(PrescribedSet.self, from: oldCache)

  #expect(restored.percentageAnchor == .registeredOneRM)
  #expect(restored.effectivePercentageAnchor == .registeredOneRM)
}

// A pre-072 v3 cache file (no `intensity`/`load_mode` keys, RPE stored under
// `rpe`) must load with legacy semantics intact (spec 072 §5.1).
@Test func studentPlanCacheLoadsPre072LegacyPayload() async throws {
  let directory = FileManager.default.temporaryDirectory
    .appending(
      path: "StudentPlanLegacyCacheTests-\(UUID().uuidString)",
      directoryHint: .isDirectory
    )
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let studentID = UUID()
  let date = Date(timeIntervalSince1970: 1_900_000_000)
  let exercise = Exercise(
    id: UUID(),
    name: "深蹲",
    exerciseType: .mainLift,
    isCompetitionLift: true,
    muscleGroups: [.quad],
    equipment: [.barbell],
    createdAt: date
  )
  let rpeRow = PrescribedSet(id: UUID(), setIndex: 0, reps: 5, rpe: 8)
  let weightRow = PrescribedSet(id: UUID(), setIndex: 1, weightKg: 140, reps: 5)
  let planExercise = StudentPlanExercise(
    id: UUID(), exercise: exercise, sequenceIndex: 0, prescribedSets: [rpeRow, weightRow])
  let plan = StudentPlanView(
    cycleID: UUID(), weekIndex: 1, startDate: date,
    days: [StudentPlanDay(id: UUID(), date: date, exercises: [planExercise])]
  )

  // Reconstruct the exact pre-072 byte shape: today's encoding minus the keys
  // that did not exist then.
  let encoded = try MeetPRCodec.encoder.encode(plan)
  let object = try JSONSerialization.jsonObject(with: encoded)
  let stripped = strippingNewIntensityKeys(object)
  let legacyData = try JSONSerialization.data(withJSONObject: stripped)
  try legacyData.write(
    to: directory.appending(path: "student-\(studentID.uuidString)-plan-v3.json"))

  let cache = StudentPlanCache(directory: directory)
  let restored = try #require(await cache.loadPlan(studentID: studentID))

  let sets = restored.days[0].exercises[0].prescribedSets
  #expect(sets[0].isLegacyPrescription)
  #expect(sets[0].rpe == 8)
  #expect(sets[0].weightKg == nil)
  #expect(sets[1].isLegacyPrescription)
  #expect(sets[1].weightKg == 140)
  #expect(sets[1].rpe == nil)
}

private func strippingNewIntensityKeys(_ object: Any) -> Any {
  if var dictionary = object as? [String: Any] {
    dictionary.removeValue(forKey: "intensity")
    dictionary.removeValue(forKey: "load_mode")
    return dictionary.mapValues(strippingNewIntensityKeys)
  }
  if let array = object as? [Any] {
    return array.map(strippingNewIntensityKeys)
  }
  return object
}

@Test func studentPlanCacheKeepsWeekDatesAndReadsLegacySnapshots() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let cache = StudentPlanCache(directory: directory)
  let student = UUID()
  let monday = try Date("2026-12-21T00:00:00Z", strategy: .iso8601)
  let tuesday = monday.addingTimeInterval(86_400)
  let day = StudentPlanDay(
    id: UUID(), date: monday, coachDate: monday, shiftedToDate: tuesday, exercises: [])
  let plan = StudentPlanView(
    cycleID: UUID(), dateWindow: TrainingDateWindow(from: monday, to: nil),
    weekIndex: 1, startDate: monday, days: [day])
  try await cache.saveSnapshot(plan: plan, studentID: student)
  #expect(await cache.loadPlan(id: plan.cycleID, studentID: student) == plan)
  let legacy = StudentPlanView(
    cycleID: UUID(), weekIndex: 1, startDate: monday,
    days: [StudentPlanDay(id: UUID(), date: monday, exercises: [])])
  var json = try #require(
    JSONSerialization.jsonObject(with: MeetPRCodec.encoder.encode(legacy)) as? [String: Any])
  json["week_date_options"] = [["week_number": 1, "dates": ["2026-12-21"]]]
  let file = directory.appending(path: "student-\(student)-plan-v3.json")
  try JSONSerialization.data(withJSONObject: json).write(to: file)
  #expect(await cache.loadPlan(studentID: student) == legacy)
}

import CoreModels
import Foundation
import Networking
import Testing

@Test func tempoContractKeepsMixedPlansAndIsolatesMalformedExercises() throws {
  let invalid: [[String: Any]] = [
    [:], ["tempo": NSNull(), "tempo_label": NSNull(), "tempo_text": NSNull()],
    ["tempo": NSNull()], ["tempo_label": NSNull()], ["tempo": []],
    ["tempo": "2"], ["tempo": [["seconds": "2"]]],
    ["tempo": [["seconds": 2, "phase": false]]], ["tempo_label": 2], ["tempo_text": 2],
    ["tempo": [["seconds": -1]]], ["tempo_label": "3-1-0"],
  ]
  let samples = try tempoContractSamples()
  let sample = try #require(samples.first { $0["tempo_text"] as? String == "触胸暂停2秒" })
  var rows = invalid.map { $0.isEmpty ? [:] : sample.merging($0) { _, new in new } }
  var extended = sample
  extended["tempo"] = [["seconds": 2, "phase": "触胸暂停", "extra": 0]]
  rows.insert(extended, at: 0)
  rows.append(["tempo": [["seconds": 0, "phase": NSNull()]], "tempo_label": "0"])
  let tree = try tempoPlan(rows)
  #expect(tree.exercises.count == rows.count)
  #expect(tree.sets.count == rows.count)
  #expect(tree.exercises.first?.tempo?.text == "触胸暂停2秒")
  #expect(tree.exercises.first?.tempo?.phases.first?.phase == "触胸暂停")
  #expect(tree.exercises.dropFirst().dropLast().allSatisfy { $0.tempo == nil && $0.notes == "cue" })
  #expect(tree.exercises.last?.tempo?.label == "0")
}

private func tempoContractSamples() throws -> [[String: Any]] {
  let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
  let url = root.appending(path: "specs/138-tempo-field/contract-samples.json")
  return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
}

@Test func tempoContractDecodesEverySharedSample() throws {
  let samples = try tempoContractSamples()
  try #require(!samples.isEmpty)
  let tree = try tempoPlan(samples)
  try #require(tree.exercises.count == samples.count)
  for (exercise, sample) in zip(tree.exercises, samples) {
    let tempo = try #require(exercise.tempo)
    #expect(tempo.label == sample["tempo_label"] as? String)
    #expect(tempo.text == sample["tempo_text"] as? String)
    let phases = try #require(sample["tempo"] as? [[String: Any]])
    #expect(tempo.phases.map(\.seconds) == phases.compactMap { $0["seconds"] as? Int })
    #expect(tempo.phases.map(\.phase) == phases.map { $0["phase"] as? String })
  }
}

@Test func tempoContractPlanCacheIsolatesDamagedSecondsOnDisk() async throws {
  let samples = try tempoContractSamples()
  let pause = try #require(samples.first { $0["tempo_label"] as? String == "10" })
  let squat = try #require(samples.first { $0["tempo_label"] as? String == "3-1-0" })
  let tree = try tempoPlan([pause, squat, [:]])
  try #require(tree.exercises.map { $0.tempo?.label } == ["10", "3-1-0", nil])
  try #require(tree.sets.count == 3)
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let cache = PlanCache(directory: directory)
  try await cache.save(plan: tree)
  let restored = await cache.loadPlan(id: tree.plan.id)
  #expect(restored == tree)
  let file = directory.appending(path: "plan-\(tree.plan.id).json")
  let saved = try String(contentsOf: file, encoding: .utf8)
  let damaged = saved.replacing("\"seconds\":10", with: "\"seconds\":\"10\"")
  try #require(saved != damaged)
  try Data(damaged.utf8).write(to: file)
  let loaded = await cache.loadPlan(id: tree.plan.id)
  #expect(FileManager.default.fileExists(atPath: file.path))
  let recovered = try #require(loaded)
  #expect(recovered.plan == tree.plan)
  #expect(recovered.days == tree.days)
  #expect(recovered.sets == tree.sets)
  #expect(recovered.exercises.dropFirst() == tree.exercises.dropFirst())
  let first = tree.exercises[0]
  #expect(
    recovered.exercises.first
      == PlanExercise(
        id: first.id, planDayID: first.planDayID, exerciseID: first.exerciseID,
        isMainLift: first.isMainLift, sortOrder: first.sortOrder, notes: first.notes))
}

private func tempoPlan(_ rows: [[String: Any]]) throws -> TrainingPlanTree {
  let planID = UUID().uuidString
  let dayID = UUID().uuidString
  let exercises = rows.enumerated().map { index, fields in
    let exerciseID = UUID().uuidString
    let set: [String: Any] = [
      "id": UUID().uuidString, "plan_exercise_id": exerciseID, "set_number": 1,
      "target_reps": 5, "set_type": "working", "created_at": "2026-12-20T12:00:00Z",
    ]
    return fields.merging([
      "id": exerciseID, "plan_day_id": dayID, "exercise_id": UUID().uuidString,
      "sort_order": index, "is_main_lift": false, "notes": "cue", "sets": [set],
    ]) { _, new in new }
  }
  let day: [String: Any] = [
    "id": dayID, "plan_id": planID, "day_of_week": 1, "week_number": 1,
    "sort_order": 0, "exercises": exercises,
  ]
  let plan: [String: Any] = [
    "id": planID, "trainee_id": UUID().uuidString, "name": "Cycle",
    "start_date": "2026-12-21", "end_date": "2026-12-27", "plan_weeks": 1,
    "source": "coach", "status": "published", "days": [day],
    "created_at": "2026-12-20T12:00:00Z", "updated_at": "2026-12-20T12:00:00Z",
  ]
  let dto = try MeetPRCodec.decoder.decode(
    PlanWithChildrenDTO.self, from: JSONSerialization.data(withJSONObject: plan)
  )
  let encoded = try MeetPRCodec.encoder.encode(dto)
  let decoded = try MeetPRCodec.decoder.decode(PlanWithChildrenDTO.self, from: encoded)
  #expect(decoded.days == dto.days)
  return dto.toDomain()
}

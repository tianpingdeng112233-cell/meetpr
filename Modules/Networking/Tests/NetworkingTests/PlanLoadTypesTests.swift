import CoreModels
import Foundation
import Testing

@testable import Networking

@Test(arguments: ["free_weight", "bodyweight"])
func planLoadTypesDecodeNullLegacyTargets(mode: String) throws {
  let data = Data(
    """
    {"id":"90000000-0000-0000-0000-000000000001",
     "plan_exercise_id":"80000000-0000-0000-0000-000000000001",
     "set_number":1,"target_reps":15,"intensity_mode":null,"target_value":null,
     "load_mode":"\(mode)","target_rpe":"8","set_type":"working",
     "created_at":"2026-04-25T12:00:00Z"}
    """.utf8)
  let dto = try MeetPRCodec.decoder.decode(PlanSetDTO.self, from: data)
  #expect(dto.loadMode?.rawValue == mode)
  #expect(dto.intensityMode == nil)
  #expect(dto.targetValue == nil)
  #expect(dto.toDomain().targetRPE == 8)
  let domain = try MeetPRCodec.decoder.decode(PlanSet.self, from: data)
  #expect(domain == dto.toDomain())
  let restored = try MeetPRCodec.decoder.decode(
    PlanSet.self, from: MeetPRCodec.encoder.encode(domain))
  #expect(restored == domain)
}

@Test(arguments: ["", #""top_set_drop_kg":null,"#, #""top_set_drop_kg":"7.5","#])
func topSetDropPlanDecoding(field: String) throws {
  let data = Data(
    """
    {"id":"90000000-0000-0000-0000-000000000001",
     "plan_exercise_id":"80000000-0000-0000-0000-000000000001",
     "set_number":2,"target_reps":5,\(field)
     "load_mode":"free_weight","target_rpe":"7","set_type":"working",
     "created_at":"2026-04-25T12:00:00Z"}
    """.utf8)
  let dto = try MeetPRCodec.decoder.decode(PlanSetDTO.self, from: data)
  let domain = try MeetPRCodec.decoder.decode(PlanSet.self, from: data)
  #expect(domain.topSetDropKg == (field.contains("7.5") ? 7.5 : nil))
  #expect(domain.targetRPE == 7)
  #expect(domain == dto.toDomain())
  let restored = try MeetPRCodec.decoder.decode(
    PlanSet.self, from: MeetPRCodec.encoder.encode(domain))
  #expect(restored == domain)
}

@Test(arguments: ["squat", "bench", "deadlift", "future"])
func referenceSetPlanDecoding(lift: String) throws {
  let key = UUID()
  let ref = UUID()
  let data = Data(
    """
    {"id":"\(UUID())","row_key":"\(key)","plan_day_id":"\(UUID())",
     "exercise_id":"\(UUID())","is_main_lift":false,"sort_order":2,
     "sets":[{"id":"\(UUID())","plan_exercise_id":"\(UUID())","set_number":4,
     "target_reps":5,"load_mode":"pct","target_pct":"92","pct_anchor":"top_set",
     "ref_row_key":"\(ref)","ref_set_number":2,"ref_actual_kg":"190.5",
     "set_type":"working","created_at":"2026-04-25T12:00:00Z"},
     {"id":"\(UUID())","plan_exercise_id":"\(UUID())","set_number":5,
     "target_reps":5,"target_pct":"75","pct_lift":"\(lift)","ref_row_key":null,
     "set_type":"working","created_at":"2026-04-25T12:00:00Z"}]}
    """.utf8)
  let dto = try MeetPRCodec.decoder.decode(PlanExerciseDTO.self, from: data)
  #expect(dto.toDomain().rowKey == key)
  let set = try #require(dto.sets.first?.toDomain())
  #expect(set.refRowKey == ref)
  #expect(set.refSetNumber == 2)
  #expect(set.refActualKg == 190.5)
  #expect(dto.sets.last?.toDomain().pctLift == LiftFamily(rawValue: lift))
  let restored = try MeetPRCodec.decoder.decode(
    PlanExerciseDTO.self, from: MeetPRCodec.encoder.encode(dto))
  #expect(restored == dto)
  for planSet in dto.sets.map({ $0.toDomain() }) {
    let decoded = try MeetPRCodec.decoder.decode(
      PlanSet.self, from: MeetPRCodec.encoder.encode(planSet))
    #expect(decoded == planSet)
  }
}

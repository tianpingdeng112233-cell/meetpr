import CoreModels
import Foundation
import Testing

@testable import Networking

private let contents = """
  {"b":{"name":"B","items":[{"kind":"exercise","name":"鸟狗"}]},
   "a":{"name":"A","items":[
     {"kind":"heading","text":"呼吸"},{"kind":"future","text":"skip"},
     {"kind":"exercise","name":"死虫","name_en":"Dead bug","volume":"5 次","note":"收紧",
      "exercise_id":"00000000-0000-4000-8000-000000000511"}]}}
  """

private func decodeDay(reference: String?, templates: String?) throws -> PlanDay {
  let json = """
    {
      "id":"00000000-0000-4000-8000-000000000501",
      "trainee_id":"00000000-0000-4000-8000-000000000502",
      "name":"Cycle","start_date":"2026-12-21","end_date":"2026-12-27",
      "plan_weeks":1,"source":"coach","status":"published",
      "created_at":"2026-12-20T12:00:00Z","updated_at":"2026-12-20T12:00:00Z",
      \(templates.map { "\"warmup_contents\":\($0)," } ?? "")
      "days":[{
        "id":"00000000-0000-4000-8000-000000000505",
        "plan_id":"00000000-0000-4000-8000-000000000501",
        \(reference.map { "\"warmup\":\($0)," } ?? "")
        "day_of_week":3,"week_number":1,"sort_order":1,"exercises":[]
      }]
    }
    """
  let detail = try MeetPRCodec.decoder.decode(PlanWithChildrenDTO.self, from: Data(json.utf8))
  let roundTrip = try MeetPRCodec.decoder.decode(
    PlanWithChildrenDTO.self, from: MeetPRCodec.encoder.encode(detail))
  return try #require(roundTrip.toDomain().days.first)
}

@Test func preTrainingWarmupDecodesOrderedKeysAndSkipsUnknownItems() throws {
  let reference = #"{"keys":["a","missing","b"],"done_at":"2026-12-23T12:00:00Z"}"#
  let day = try decodeDay(reference: reference, templates: contents)
  let warmup = try #require(day.warmup)
  #expect(warmup.doneAt != nil)
  #expect(day.completedAt == nil)
  #expect(warmup.sections.map(\.title) == ["呼吸", "B"])
  #expect(warmup.sections.flatMap(\.exercises).map(\.name) == ["死虫", "鸟狗"])
  #expect(warmup.sections.first?.exercises.first?.exerciseID?.uuidString.hasSuffix("511") == true)
}

@Test func preTrainingWarmupLegacyAndIncompletePlansStillDecode() throws {
  for reference in [nil, "null", "{}", #"{"keys":null}"#, #"{"keys":["unknown"]}"#] {
    let day = try decodeDay(reference: reference, templates: contents)
    #expect(day.warmup == nil)
  }
  for templates in [nil, "null", "{}", #"{"a":{"items":null}}"#] {
    let day = try decodeDay(reference: #"{"keys":["a"]}"#, templates: templates)
    #expect(day.warmup == nil)
  }
  let legacy = try decodeDay(reference: nil, templates: nil)
  #expect(legacy.warmup == nil)
}

@Test func preTrainingWarmupPostsAndAdvertisesCapsOnTrainingWrites() async throws {
  let dayID = UUID()
  let client = APIClient(environment: ["MEETPR_API_BASE_URL": "https://api.test"]) { request in
    #expect(request.httpMethod == "POST")
    #expect(
      request.value(forHTTPHeaderField: "X-MeetPR-Caps") == "set-weight-nullable,tempo,warmup")
    let path = try #require(request.url?.path)
    let json: String
    if path.hasSuffix("/sets/log") {
      json = #"{"id":"\#(UUID())","logged_at":"2026-12-23T12:00:00Z"}"#
    } else if path.hasSuffix("/plans/days/\(dayID)/complete") {
      json = """
        {"id":"\(UUID())","plan_day_id":"\(dayID)","student_id":"\(UUID())",
         "source":"manual","completed_at":"2026-12-23T12:00:00Z"}
        """
    } else {
      #expect(path.hasSuffix("/plans/days/\(dayID)/warmup/complete"))
      json = """
        {"warmup":{"keys":["a"],"done_at":"2026-12-23T11:00:00Z"},"warmup_contents":\(contents)}
        """
    }
    return APIResponse(data: Data(json.utf8), statusCode: 200)
  }
  _ = try await client.logSet(
    .init(planExerciseID: UUID(), setIndex: 0, weightKg: 50, reps: 5, completed: true),
    accessToken: "fixture")
  _ = try await client.completePlanDay(id: dayID, accessToken: "fixture")
  let receipt = try await client.completeWarmup(id: dayID, accessToken: "fixture")
  let expected = try Date("2026-12-23T11:00:00Z", strategy: .iso8601)
  #expect(receipt.doneAt == expected)
  #expect(receipt.count == 1)
}

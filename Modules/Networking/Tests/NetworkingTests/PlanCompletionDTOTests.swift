import CoreModels
import Foundation
import Testing

@testable import Networking

@Test func planAndDayDecodeSequenceCompletionFields() throws {
  let data = Data(
    #"""
    {
      "id":"00000000-0000-4000-8000-000000000501",
      "coach_id":null,
      "trainee_id":"00000000-0000-4000-8000-000000000502",
      "name":"Cycle",
      "start_date":"2026-05-22",
      "end_date":"2026-06-18",
      "plan_weeks":4,
      "source":"coach",
      "status":"published",
      "published_at":"2026-05-23T12:00:00Z",
      "created_at":"2026-05-22T12:00:00Z",
      "updated_at":"2026-05-23T12:00:00Z"
    }
    """#
    .utf8
  )
  let plan = try MeetPRCodec.decoder.decode(PlanDTO.self, from: data)
  let publishedAt = try Date("2026-05-23T12:00:00Z", strategy: .iso8601)
  #expect(plan.publishedAt == publishedAt)

  let dayData = Data(
    #"""
    {
      "id":"00000000-0000-4000-8000-000000000505",
      "plan_id":"00000000-0000-4000-8000-000000000501",
      "day_of_week":2,
      "week_number":3,
      "sort_order":4,
      "completed_at":"2026-05-24T12:00:00Z",
      "completion_source":"auto",
      "exercises":[]
    }
    """#
    .utf8
  )
  let day = try MeetPRCodec.decoder.decode(PlanDayDTO.self, from: dayData)
  let completedAt = try Date("2026-05-24T12:00:00Z", strategy: .iso8601)
  #expect(day.completedAt == completedAt)
  #expect(day.completionSource == "auto")
}

@Test func completionResponseDecodesWireIdentity() throws {
  let data = Data(
    #"""
    {
      "id":"00000000-0000-4000-8000-000000000508",
      "plan_day_id":"00000000-0000-4000-8000-000000000505",
      "student_id":"00000000-0000-4000-8000-000000000502",
      "source":"manual",
      "completed_at":"2026-05-24T12:00:00Z"
    }
    """#
    .utf8
  )
  let completion = try MeetPRCodec.decoder.decode(PlanDayCompletionDTO.self, from: data)

  #expect(completion.source == "manual")
  #expect(completion.planDayID.uuidString.hasSuffix("0505"))
}

@Test func weekDateFieldsSurvivePlanDetailRoundTrip() throws {
  let data = Data(
    #"""
    {
      "id":"00000000-0000-4000-8000-000000000501",
      "trainee_id":"00000000-0000-4000-8000-000000000502",
      "name":"Cycle","start_date":"2026-12-21","end_date":"2026-12-27",
      "plan_weeks":1,"source":"coach","status":"published",
      "created_at":"2026-12-20T12:00:00Z","updated_at":"2026-12-20T12:00:00Z",
      "days":[{
        "id":"00000000-0000-4000-8000-000000000505",
        "plan_id":"00000000-0000-4000-8000-000000000501",
        "day_of_week":3,"week_number":1,"sort_order":1,"exercises":[],
        "coach_date":"2026-12-23","shifted_to_date":"2026-12-24"
      }],
      "date_window":{"from":"2026-12-21","to":null},
      "week_date_options":[{"week_number":1,"dates":["2026-12-23","2026-12-24"]}]
    }
    """#.utf8)
  let detail = try MeetPRCodec.decoder.decode(PlanWithChildrenDTO.self, from: data)
  let encoded = try MeetPRCodec.encoder.encode(detail)
  let json = try #require(String(data: encoded, encoding: .utf8))
  #expect(json.contains("date_window"))
  let window = try #require(detail.dateWindow)
  #expect(window.end == nil)
  #expect(!json.contains("week_date_options"))
  #expect(json.contains("coach_date"))
}

@Test func trainingDateWriteUsesOnlyDateStringsAndDecodesEntirePlan() async throws {
  let planID = UUID()
  let dayID = UUID()
  let api = APIClient(environment: ["MEETPR_API_BASE_URL": "https://api.test"]) { request in
    #expect(request.httpMethod == "PUT")
    #expect(request.url?.path.hasSuffix("/plans/\(planID)/training-dates") == true)
    let body = try JSONDecoder().decode(
      [String: [[String: String]]].self, from: #require(request.httpBody))
    #expect(
      body == [
        "days": [
          ["day_id": dayID.uuidString, "from_date": "2026-12-23", "to_date": "2026-12-24"]
        ]
      ])
    return APIResponse(
      data: Data(
        """
        {"days":[{"day_id":"\(dayID)","date":"2026-12-24","coach_date":"2026-12-23"},
        {"day_id":"00000000-0000-4000-8000-000000000501","date":"2027-01-01","coach_date":null}],
        "date_window":{"from":"2026-12-21","to":"2027-01-08"},"week_date_options":[]}
        """.utf8), statusCode: 200)
  }
  let from = try Date("2026-12-23T00:00:00Z", strategy: .iso8601)
  let result = try await api.updateTrainingDates(
    planID: planID,
    days: [
      .init(dayID: dayID, from: from, to: from.addingTimeInterval(86_400))
    ], accessToken: "fixture")
  #expect(result.days.first?.dayID == dayID)
  #expect(result.days.first?.coachDate == from)
  #expect(result.days.count == 2)
  let end = try Date("2027-01-08T00:00:00Z", strategy: .iso8601)
  #expect(result.dateWindow?.end == end)
  let disabled = try MeetPRCodec.decoder.decode(
    WeekDateResponse.self, from: Data(#"{"days":[],"week_date_options":[]}"#.utf8))
  #expect(disabled.dateWindow == nil)
}

@Test func updateNotesReadHighestNumberAndAcceptEmptyAcknowledgement() async throws {
  let api = APIClient(environment: ["MEETPR_API_BASE_URL": "https://api.test"]) { request in
    if request.httpMethod == "GET" {
      #expect(request.url?.path.hasSuffix("/me/intros") == true)
      let json = """
        {"seen":["student_update_2","student_update_12","student_update_4",
        "student_update_40x","student_update_+50","other_99"]}
        """
      return APIResponse(data: Data(json.utf8), statusCode: 200)
    }
    #expect(request.httpMethod == "PUT")
    #expect(request.url?.path.hasSuffix("/me/intros/student_update_13") == true)
    return APIResponse(data: Data(), statusCode: 204)
  }
  #expect(try await api.seenUpdateNumber(accessToken: "fixture") == 12)
  try await api.markUpdateSeen(13, accessToken: "fixture")
}

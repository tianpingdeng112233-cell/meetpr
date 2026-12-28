import Foundation
import Networking
import Testing

@testable import StudentKit

struct TrainingIntroTests {
  @Test func trainingIntroPrioritizesPlanThenDatesThenHistory() {
    var opportunity = TrainingIntroOpportunity(
      eligible: true, bound: true, movable: true, planReserved: true, training: true)
    #expect(opportunity.next(seen: [], consumed: false) == nil)
    opportunity.planReserved = false
    #expect(opportunity.next(seen: [], consumed: false) == .dates)
    #expect(opportunity.next(seen: [.dates], consumed: false) == .history)
    #expect(opportunity.next(seen: [.dates, .history], consumed: false) == nil)
    #expect(opportunity.next(seen: [.dates], consumed: true) == nil)
    opportunity.movable = false
    #expect(opportunity.next(seen: [], consumed: false) == .history)
    opportunity.inProgress = true
    #expect(opportunity.next(seen: [], consumed: false) == nil)
    opportunity.inProgress = false
    opportunity.eligible = false
    #expect(opportunity.next(seen: [], consumed: false) == nil)
  }

  @Test func unboundNewAndUnknownHistoryDoNotGetUpdate() {
    var opportunity = TrainingIntroOpportunity(
      eligible: true, bound: false, movable: false, planReserved: false, training: true)
    #expect(opportunity.next(seen: [], consumed: false) == nil)
    opportunity.bound = true
    opportunity.training = nil
    #expect(!opportunity.skipHistory)
    #expect(opportunity.next(seen: [], consumed: false) == nil)
    opportunity.training = false
    #expect(opportunity.skipHistory)
    #expect(opportunity.next(seen: [], consumed: false) == nil)
  }
}

extension TrainingIntroTests {
  @Test func introReadsBothKeysAndUsesHistoryEndpoint() async throws {
    let api = APIClient(environment: ["MEETPR_API_BASE_URL": "https://api.test"]) { request in
      if request.httpMethod == "GET" {
        #expect(request.url?.path.hasSuffix("/me/intros") == true)
        let json = #"{"seen":["student_date_calendar","student_history_picker","other"]}"#
        return APIResponse(data: Data(json.utf8), statusCode: 200)
      }
      #expect(request.httpMethod == "PUT")
      #expect(request.url?.path.hasSuffix("/me/intros/student_history_picker") == true)
      return APIResponse(data: Data(), statusCode: 204)
    }
    #expect(try await api.seenTrainingIntros(accessToken: "fixture") == [.dates, .history])
    try await api.markTrainingIntroSeen(.history, accessToken: "fixture")
  }
}

extension TrainingIntroTests {
  @MainActor @Test func legacyIntro400StaysPendingUntilRetrySucceeds() async {
    let student = UUID()
    let key = "meetpr.student_history_picker.\(student)"
    defer { UserDefaults.standard.removeObject(forKey: key) }
    func session(_ status: Int) -> WeekDateSession {
      let api = APIClient(transport: { request in
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.path.hasSuffix("/me/intros/student_history_picker") == true)
        return APIResponse(data: Data(), statusCode: status)
      })
      let plans = BackendStudentPlanRepository(
        api: api, session: AddedCacheSession(student: student))
      return WeekDateSession(studentID: student, plans: plans)
    }
    UserDefaults.standard.set("pending", forKey: key)
    let legacy = session(400)
    await legacy.retryIntro()
    #expect(UserDefaults.standard.string(forKey: key) == "pending")
    await legacy.considerIntro(
      .init(
        eligible: true, bound: true, movable: false,
        planReserved: false, training: true))
    #expect(legacy.intro == nil)
    await session(204).retryIntro()
    #expect(UserDefaults.standard.string(forKey: key) == "seen")
  }
}

extension TrainingIntroTests {
  @Test func introUsesOnlyEarlierServerDates() async throws {
    let student = UUID()
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let today = Date(timeIntervalSince1970: 1_796_644_800)
    func check(_ date: String, fields: String, offline: Bool = false) async throws -> Bool? {
      let json = """
        {"logs":[{"id":"\(UUID())","student_id":"\(student)","completed":true,
        "set_index":0,"reps":5,"weight_kg":"60","logged_date":"\(date)",
        "logged_at":"2026-12-07T10:00:00Z",\(fields)}]}
        """
      let api = APIClient { _ in
        if offline { throw URLError(.notConnectedToInternet) }
        return APIResponse(data: Data(json.utf8), statusCode: 200)
      }
      let repository = BackendStudentTrainingLogRepository(
        api: api, session: AddedCacheSession(student: student),
        cache: TrainingLogCache(directory: directory))
      let ledger = try await repository.fetchAllLogs(
        studentID: student, in: Date(timeIntervalSince1970: 0)...today)
      return ledger.trainingBeforeIntro
    }
    let planned = #""plan_exercise_id":"\#(UUID())""#
    #expect(try await check("2026-12-07", fields: planned) == false)
    #expect(try await check("2026-12-06", fields: planned + #","is_warmup":true"#) == true)
    #expect(try await check("2026-12-06", fields: planned + #","filled_by":"hold""#) == true)
    #expect(try await check("2026-12-06", fields: #""plan_exercise_id":null"#) == true)
    #expect(try await check("2026-12-06", fields: planned) == true)
    #expect(try await check("2026-12-06", fields: planned, offline: true) == nil)
  }
}

extension TrainingIntroTests {
  @MainActor @Test func failedIntroCheckRunsOnlyOncePerAccount() async {
    let student = UUID()
    let first = await TrainingIntroLaunch.history(studentID: student) { nil }
    let retry = await TrainingIntroLaunch.history(studentID: student) {
      Issue.record("Repeated the first query")
      return true
    }
    #expect(first == nil && retry == nil)
    #expect(await TrainingIntroLaunch.history(studentID: UUID()) { true } == true)
  }
}

extension TrainingIntroTests {
  @MainActor @Test func dateCalendarHasItsOwnLocalAcknowledgement() async {
    let student = UUID()
    let key = "meetpr.student_date_calendar.\(student)"
    defer { UserDefaults.standard.removeObject(forKey: key) }
    UserDefaults.standard.set("pending", forKey: key)
    let api = APIClient(transport: { request in
      #expect(request.httpMethod == "PUT")
      #expect(request.url?.path.hasSuffix("/me/intros/student_date_calendar") == true)
      return APIResponse(data: Data(), statusCode: 204)
    })
    let plans = BackendStudentPlanRepository(
      api: api, session: AddedCacheSession(student: student))
    let session = WeekDateSession(studentID: student, plans: plans)
    await session.retryIntro()
    #expect(UserDefaults.standard.string(forKey: key) == "seen")
  }
}

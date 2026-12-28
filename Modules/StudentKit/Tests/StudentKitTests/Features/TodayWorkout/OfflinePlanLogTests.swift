import CoreModels
import Foundation
import Networking
import RepositoryContracts
import Testing

@testable import StudentKit

@MainActor
struct OfflinePlanLogTests {
  @Test func tokenRefreshTimeoutRestoresExactCheckedSet() async throws {
    let visit = try WorkoutVisit()
    defer { visit.cleanUp() }
    try await visit.loadOnline(at: visit.today)
    let reopened = visit.reopen(at: visit.today, session: RefreshTimeout(student: visit.student))
    await reopened.load(dayID: visit.day.id, studentID: visit.student)
    #expect(reopened.displayedPlan?.cycleID == visit.plan.cycleID)
    #expect(reopened.currentDrafts?.filter(\.completed).map(\.loggedSetID) == [visit.setID])
  }
}

private struct RefreshTimeout: SessionStateReader {
  let student: UUID
  func accessToken() async throws -> String { throw URLError(.timedOut) }
  func currentUser() async throws -> User {
    try await AddedCacheSession(student: student).currentUser()
  }
}

private struct WorkoutVisit: Sendable {
  let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
  let student = UUID()
  let setID = UUID()
  let today: Date
  let plan: StudentPlanView
  var day: StudentPlanDay { plan.days[0] }

  init() throws {
    let today = try Date("2026-10-14T12:00:00Z", strategy: .iso8601)
    self.today = today
    let seed = StudentDemoSeed.makePlanView(today: today)
    let days = [
      StudentPlanDay(id: UUID(), date: today, exercises: seed.days[0].exercises),
      StudentPlanDay(
        id: UUID(), dayOfWeek: 2, date: today.addingTimeInterval(2 * 86_400),
        exercises: seed.days[1].exercises),
    ]
    plan = StudentPlanView(cycleID: UUID(), weekIndex: 1, startDate: today, days: days)
  }

  func cleanUp() { try? FileManager.default.removeItem(at: directory) }

  func response(reps: Int) -> APIResponse {
    let json = """
      {"logs":[{"id":"\(setID)","student_id":"\(student)",
      "plan_exercise_id":"\(day.exercises[0].id)","set_index":0,"weight_kg":"90",
      "reps":\(reps),"completed":true,"logged_at":"2026-10-14T11:00:00Z"}]}
      """
    return APIResponse(data: Data(json.utf8), statusCode: 200)
  }

  @MainActor func loadOnline(at now: Date) async throws {
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let api = APIClient { request in
      guard request.url?.query?.contains("scope=all") == true else {
        return APIResponse(data: Data(#"{"logs":[]}"#.utf8), statusCode: 200)
      }
      return response(reps: 5)
    }
    let logs = BackendStudentTrainingLogRepository(
      api: api, session: AddedCacheSession(student: student),
      cache: TrainingLogCache(directory: directory))
    let model = TodayWorkoutViewModel(plans: plans, logs: logs, now: { now })
    await model.load(dayID: day.id, studentID: student)
    try #require(model.currentDrafts?.filter(\.completed).map(\.loggedSetID) == [setID])
    try await StudentPlanCache(directory: directory).save(plan: plan, studentID: student)
    // Put the actual file timestamps on the injected workout clock.
    for url in try FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: nil)
    {
      try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
    }
  }

  @MainActor func reopen(at now: Date, session: (any SessionStateReader)? = nil)
    -> TodayWorkoutViewModel
  {
    let session = session ?? AddedCacheSession(student: student)
    let api = APIClient { _ in throw URLError(.notConnectedToInternet) }
    let plans = BackendStudentPlanRepository(
      api: api, session: session, cache: StudentPlanCache(directory: directory),
      catalogCache: ExerciseCatalogCache(directory: directory))
    let logs = BackendStudentTrainingLogRepository(
      api: api, session: session, cache: TrainingLogCache(directory: directory))
    return TodayWorkoutViewModel(plans: plans, logs: logs, now: { now })
  }
}

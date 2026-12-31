import CoreModels
import Foundation
import Networking
import RepositoryContracts
import Testing

@testable import StudentKit

@MainActor
struct OfflinePlanLogTests {
  @Test(arguments: [0, 1, 5])
  func offlineNextDayRestoresCheckedSetAfterLastRecommendation(days: Int) async throws {
    let visit = try WorkoutVisit(afterLastRecommendation: true)
    defer { visit.cleanUp() }
    try await visit.loadOnline(at: visit.today)
    let reopened = visit.reopen(at: visit.today.addingTimeInterval(Double(days) * 86_400))
    await reopened.load(dayID: visit.day.id, studentID: visit.student)
    #expect(reopened.displayedPlan?.cycleID == visit.plan.cycleID, "state = \(reopened.state)")
    #expect(reopened.currentDrafts?.filter(\.completed).map(\.loggedSetID) == [visit.setID])
  }

  @Test func defaultSelectionRestoresCurrentPlanOnly() async throws {
    let visit = try WorkoutVisit(afterLastRecommendation: true)
    defer { visit.cleanUp() }
    try await visit.loadOnline(at: visit.today)
    let tomorrow = visit.today.addingTimeInterval(86_400)
    let current = visit.reopen(at: tomorrow)
    await current.load(dayID: nil, studentID: visit.student)
    #expect(current.displayedPlan?.cycleID == visit.plan.cycleID)
    #expect(current.currentDrafts != nil)

    var other = visit.plan
    other.handoff = StudentPlanHandoff(currentPlanID: UUID(), plans: [])
    let browsing = visit.reopen(at: tomorrow)
    await browsing.load(dayID: visit.day.id, studentID: visit.student, preloadedPlan: other)
    guard case .error = browsing.state else {
      Issue.record("Browsing a different cycle requires an exact ledger")
      return
    }
  }

  @Test func beforeLastRecommendationOnlyExactRangeWorks() async throws {
    let visit = try WorkoutVisit()
    defer { visit.cleanUp() }
    let tomorrow = visit.today.addingTimeInterval(86_400)
    try await StudentPlanCache(directory: visit.directory).save(
      plan: visit.plan, studentID: visit.student)
    try await TrainingLogCache(directory: visit.directory).save(
      logs: [], studentID: visit.student, from: "2026-10-13", endDate: "2026-10-17")
    let shorter = visit.reopen(at: tomorrow)
    await shorter.load(dayID: visit.day.id, studentID: visit.student)
    guard case .error = shorter.state else {
      Issue.record("A future recommendation must keep exact reads")
      return
    }
    try await visit.loadOnline(at: visit.today)
    let exact = visit.reopen(at: tomorrow)
    await exact.load(dayID: visit.day.id, studentID: visit.student)
    #expect(exact.currentDrafts?.first?.loggedSetID == visit.setID)
  }

  @Test func pendingSetSurvivesAnotherOfflineLaunch() async throws {
    let visit = try WorkoutVisit(afterLastRecommendation: true)
    defer { visit.cleanUp() }
    try await visit.loadOnline(at: visit.today)
    let tomorrow = visit.today.addingTimeInterval(86_400)
    func queue() throws -> SetSyncQueue {
      try SetSyncQueue(
        studentID: visit.student, storage: FileSetSyncStorage(directory: visit.directory),
        now: { tomorrow }, send: { _ in throw URLError(.notConnectedToInternet) })
    }
    let first = visit.reopen(at: tomorrow, queue: try queue())
    await first.load(dayID: visit.day.id, studentID: visit.student)
    try #require(first.currentDrafts?.first?.loggedSetID == visit.setID)
    first.updateWeight(rowIndex: 1, weight: 105)
    try #require(await first.commitSet(rowIndex: 1))

    let restored = try queue()
    #expect(restored.pendingCount == 1)
    let second = visit.reopen(at: tomorrow, queue: restored)
    await second.load(dayID: nil, studentID: visit.student)
    let completed = try #require(second.currentDrafts?.filter(\.completed))
    #expect(completed.count == 2)
    #expect(completed.first?.loggedSetID == visit.setID)
    #expect(completed.last?.actualWeight == 105)
    #expect(restored.pendingCount == 1)
  }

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

  init(afterLastRecommendation: Bool = false) throws {
    let today = try Date("2026-10-14T12:00:00Z", strategy: .iso8601)
    self.today = today
    let start = afterLastRecommendation ? today.addingTimeInterval(-3 * 86_400) : today
    let seed = StudentDemoSeed.makePlanView(today: today)
    let days = [
      StudentPlanDay(id: UUID(), date: start, exercises: seed.days[0].exercises),
      StudentPlanDay(
        id: UUID(), dayOfWeek: 2, date: start.addingTimeInterval(2 * 86_400),
        exercises: seed.days[1].exercises),
    ]
    plan = StudentPlanView(cycleID: UUID(), weekIndex: 1, startDate: start, days: days)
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
      if request.url?.query?.contains("from=1970-01-01") != true {
        let expected =
          plan.startDate < today
          ? "from=2026-10-10&to=2026-10-16&scope=all"
          : "from=2026-10-13&to=2026-10-18&scope=all"
        #expect(request.url?.query == expected)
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

  @MainActor func reopen(
    at now: Date, session: (any SessionStateReader)? = nil, queue: SetSyncQueue? = nil
  )
    -> TodayWorkoutViewModel
  {
    let session = session ?? AddedCacheSession(student: student)
    let api = APIClient { _ in throw URLError(.notConnectedToInternet) }
    let plans = BackendStudentPlanRepository(
      api: api, session: session, cache: StudentPlanCache(directory: directory),
      catalogCache: ExerciseCatalogCache(directory: directory))
    let logs = BackendStudentTrainingLogRepository(
      api: api, session: session, cache: TrainingLogCache(directory: directory))
    return TodayWorkoutViewModel(plans: plans, logs: logs, setSyncQueue: queue, now: { now })
  }
}

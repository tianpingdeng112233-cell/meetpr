import CoreModels
import Foundation
import Networking
import Testing

@testable import StudentKit

extension DaySkipTests {
  private struct SkipResponse {
    let fixture: Data
    let handoff: StudentPlanHandoff
    let entry: PlanHandoffDTO.Entry
    let day: PlanDayDTO
    let data: Data
  }

  private func pausedAPI(_ response: SkipResponse, id: UUID, gate: SkipGate) -> APIClient {
    APIClient { request in
      if request.httpMethod == "DELETE" { return APIResponse(data: Data(), statusCode: 204) }
      if request.httpMethod == "POST" {
        let body = """
          {"skip":{"id":"\(UUID())","status":"pending","reason":"rest",
          "requested_at":"2026-12-23T10:00:00Z"}}
          """
        return APIResponse(data: Data(body.utf8), statusCode: 201)
      }
      if request.url?.path.hasSuffix("/plan-handoff") == true {
        return APIResponse(data: response.fixture, statusCode: 200)
      }
      if request.url?.path.lowercased().hasSuffix(id.uuidString.lowercased()) == true {
        await gate.pause()
        return APIResponse(data: response.data, statusCode: 200)
      }
      return APIResponse(data: Data(#"{"exercises":[]}"#.utf8), statusCode: 200)
    }
  }

  private func skipResponse(current: Bool, status: String) throws
    -> SkipResponse
  {
    let fixture = try Data(
      contentsOf: #require(
        Bundle.module.url(
          forResource: "feedback", withExtension: "json", subdirectory: "PlanHandoff")))
    let handoff = try MeetPRCodec.decoder.decode(PlanHandoffDTO.self, from: fixture)
    let entry = try #require(
      handoff.plans.first { ($0.plan.id == handoff.currentPlanID) == current })
    let day = PlanDayDTO(
      id: UUID(), planID: entry.plan.id, dayOfWeek: 1, weekNumber: 1, sortOrder: 0)
    let detail = PlanWithChildrenDTO(plan: entry.plan, days: [day])
    var json = try #require(
      JSONSerialization.jsonObject(
        with: MeetPRCodec.encoder.encode(detail)) as? [String: Any])
    var days = try #require(json["days"] as? [[String: Any]])
    if status != "none" {
      days[0]["skip"] = [
        "id": UUID().uuidString, "status": status, "reason": "rest",
        "requested_at": "2026-12-23T10:00:00Z",
      ]
    }
    json["days"] = days
    let data = try JSONSerialization.data(withJSONObject: json)
    return SkipResponse(
      fixture: fixture, handoff: handoff.handoff, entry: entry, day: day, data: data)
  }

  @Test(arguments: [false, true], ["approved", "pending", "none"])
  func latePlanReadPreservesSkipWrite(current: Bool, status: String) async throws {
    let response = try skipResponse(current: current, status: status)
    let account = response.entry.plan.traineeID
    let id = response.entry.plan.id
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let cache = StudentPlanCache(directory: directory)
    var active = StudentDemoSeed.makePlanView()
    var plan = StudentPlanProjection.project(
      detail: try MeetPRCodec.decoder.decode(PlanWithChildrenDTO.self, from: response.data),
      catalog: [])
    active.handoff = response.handoff
    plan.handoff = response.handoff
    try await cache.save(plan: current ? plan : active, studentID: account)
    try await cache.saveSnapshot(plan: plan, studentID: account)
    let gate = SkipGate()
    let api = pausedAPI(response, id: id, gate: gate)
    let repo = BackendStudentPlanRepository(
      api: api, session: AddedCacheSession(student: account), cache: cache,
      catalogCache: ExerciseCatalogCache(directory: directory))
    let read = Task {
      if current { return try await repo.refreshCurrentPlan(studentID: account) }
      return try await repo.fetchPlan(id: id, studentID: account)
    }
    await gate.wait()
    let expected: DaySkip?
    if status == "none" {
      expected = try await repo.requestSkip(
        dayID: response.day.id, studentID: account, clientID: UUID(), reason: "rest")
    } else {
      try await repo.removeSkip(dayID: response.day.id, studentID: account)
      expected = nil
    }
    await gate.release()
    let returned = try #require(try await read.value)
    #expect(returned.days.first?.skip == expected)
    let reopened = StudentPlanCache(directory: directory)
    let stored = try #require(await reopened.loadPlan(id: id, studentID: account))
    #expect(stored.days.first?.skip == expected)
  }
}

extension DaySkipTests {
  @Test func allApprovedShowsUnnumberedStateUntilExplicitSelection() async throws {
    let initial = try plan().updatingDates { day in
      var day = day.replacingCompletion(completedAt: nil, source: nil)
      day.skip = DaySkip(id: UUID(), status: .approved, reason: "rest", requestedAt: .now)
      return day
    }
    let repo = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: initial]))
    let model = TodayWorkoutViewModel(plans: repo, logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: nil, studentID: student)
    #expect(model.trainingEmptyState == .firstPlan)
    #expect(model.currentDay == nil)
    await model.load(dayID: initial.days[0].id, studentID: student)
    #expect(model.trainingEmptyState == nil)
    #expect(model.daySkipAction(bound: true) == .restore)
  }
}

extension DaySkipTests {
  @Test func chatCannotCancelExplicitPaging() async {
    let fixture = HandoffWorkoutFixture()
    var current = fixture.current
    current.daySkipEnabled = true
    let repo = SkipPlans(current, other: fixture.upcoming)
    let model = TodayWorkoutViewModel(plans: repo, logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: nil, studentID: student)
    let gate = SkipGate()
    await repo.pause(gate, returning: current)
    let navigation = Task { await model.browseAdjacentPlan(forward: true) }
    await gate.wait()
    await model.refreshCurrentPlanIfAllowed(
      dayID: model.currentDay?.id, studentID: student, at: .now, fromChat: true)
    #expect(await repo.reads == 1)
    await gate.release()
    await navigation.value
    #expect(model.planProjection?.cycleID == fixture.upcoming.cycleID)
    #expect(model.canResumeSkipRefresh)
  }
}

extension DaySkipTests {
  @Test func handedOffApprovalWaitsForInteraction() async throws {
    let initial = try plan()
    let first = initial.days[0].id
    var skip = DaySkip(id: UUID(), status: .pending, reason: "rest", requestedAt: .now)
    let pending = initial.settingSkip(skip, for: first)
    let repo = SkipPlans(pending)
    let model = TodayWorkoutViewModel(plans: repo, logs: InMemoryStudentTrainingLogRepository())
    await model.load(dayID: first, studentID: student)
    let gate = SkipGate()
    skip.status = .approved
    await repo.pause(gate, returning: initial.settingSkip(skip, for: first))
    let task = Task { await model.load(dayID: first, studentID: student, preloadedPlan: pending) }
    await gate.wait()
    model.invalidatePlanNavigation()
    await gate.release()
    await task.value
    #expect(model.currentDay?.id == first)
    #expect(model.canResumeSkipRefresh)
    await model.refreshCurrentPlanIfAllowed(dayID: first, studentID: student, at: .now)
    #expect(model.currentDay?.id == initial.days[3].id)
  }
}

import CoreModels
import Foundation
import Networking
import Testing

@testable import StudentKit

@Test func warmupProjectionKeepsLegacyCacheDatesAndDayCompletion() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let cache = StudentPlanCache(directory: directory)
  let student = UUID()
  let (tree, exercise) = intensityProjectionFixture()
  let legacy = StudentPlanProjection.project(tree: tree, catalog: [exercise], weekIndex: 1)
  try await cache.save(plan: legacy, studentID: student)
  let file = directory.appending(path: "student-\(student)-plan-v3.json")
  #expect(try !String(contentsOf: file, encoding: .utf8).contains("\"warmup\""))
  #expect(await cache.loadPlan(studentID: student) == legacy)
  let source = tree.days[0]
  let routine = PreTrainingWarmup(sections: [
    .init(
      "呼吸",
      exercises: [
        .init("旧名", exerciseID: exercise.id), .init("自建", exerciseID: UUID()),
      ])
  ])
  let day = PlanDay(
    id: source.id, planID: tree.plan.id, dayOfWeek: 2, weekNumber: 1, sortOrder: 0,
    warmup: routine)
  let plan = StudentPlanProjection.project(
    tree: .init(plan: tree.plan, days: [day], exercises: tree.exercises, sets: tree.sets),
    catalog: [exercise], weekIndex: 1)
  try await cache.save(plan: plan, studentID: student)
  let cached = try #require(await cache.loadPlan(studentID: student)?.days.first)
  let names = cached.warmup?.sections.first?.exercises.map(\.name)
  #expect(names == [exercise.name, "自建"])
  #expect(cached.exercises == legacy.days.first?.exercises)
  #expect(cached.moving(to: .now, coach: cached.date).warmup == cached.warmup)
  #expect(cached.replacingCompletion(completedAt: .now, source: "manual").warmup == cached.warmup)
}

@Test func warmupInMemoryCompletionOnlyFreezesWarmup() async throws {
  let student = UUID()
  let done = Date(timeIntervalSince1970: 2_000_000_000)
  let plan = StudentDemoSeed.makePlanView().updatingDates { day in
    var copy = day
    copy.warmup = .init(sections: [.init("呼吸", exercises: [.init("鸟狗")])])
    return copy
  }
  let repository = InMemoryStudentPlanRepository(
    store: TestStudentPlanStore(seed: [student: plan]), now: { done })
  let day = plan.days[0]
  let receipt = try await repository.completeWarmup(id: day.id, studentID: student)
  #expect(receipt.doneAt == done)
  #expect(try await repository.completeWarmup(id: day.id, studentID: student) == receipt)
  let saved = try #require(try await repository.fetchCurrentPlan(studentID: student))
  #expect(saved.days[0].warmup == receipt)
  #expect(saved.days[1].warmup?.doneAt == nil)
  #expect(saved.days[0].completedAt == day.completedAt)
  #expect(saved.days[0].exercises == day.exercises)
  #expect(
    StudentPlanSequence.cursorDay(in: saved)?.id == StudentPlanSequence.cursorDay(in: plan)?.id)
}

private struct WarmupAccount: SessionStateReader {
  let id: UUID

  func accessToken() async throws -> String { "fixture" }
  func currentUser() async throws -> User {
    User(
      id: id, phone: "", unitSystem: .metric, role: .coachedStudent, createdAt: .now,
      updatedAt: .now)
  }
}

@Test func warmupBackendRejectsWrongAccountBeforeTransport() async {
  let api = APIClient(environment: ["MEETPR_API_BASE_URL": "https://api.test"]) { _ in
    Issue.record("Wrong account sent a request")
    throw APIError.invalidResponse
  }
  let repository = BackendStudentPlanRepository(api: api, session: WarmupAccount(id: UUID()))
  await #expect(throws: APIError.authInvalid) {
    try await repository.completeWarmup(id: UUID(), studentID: UUID())
  }
}

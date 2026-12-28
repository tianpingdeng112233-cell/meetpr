import Foundation
import Networking
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor struct SelfTrainViewTests {
  @Test func choiceHomeWorkoutAndReport() async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let seed = SelfDemo.new.seed()
    let store = SelfTrainStore(
      student: UUID(), file: file, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
    defer { store.stop() }
    let choice = try SelfChoice(store: store).inspect()
    _ = try choice.find(text: selfText("mode.question"))
    await store.choose(.independent)
    _ = try SelfHome(store: store).inspect().find(text: selfText("home.days"))
    let day = try #require(store.ledger.days.first)
    await store.start(store.ledger.workout(day: day, now: .now))
    let session = try #require(store.active)
    _ = try SelfTraining(store: store, workout: session).inspect().find(SelfWorkoutHeader.self)
    await store.update { $0.edit(session.sets[0].id) { $0.reps = 5 } }
    #expect(await store.finish(all: true) == .ready(1))
    let done = try #require(store.ledger.history.first)
    _ = try SelfReward(store: store, workout: done).inspect().find(text: selfText("reward.today"))
    _ = try SelfReview(store: store, workout: done).inspect().find(text: selfText("review.title"))
    _ = try SelfHistory(store: store).inspect().find(text: selfText("history.stats"))
    #expect(FeedbackCategory.allCases.first == .catalog)
  }
}
extension SelfTrainViewTests {
  @Test func regularStartLivePadReminderHistoryAndProfile() async throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let store = SelfTrainStore(
      student: UUID(), file: file, api: .shared, persona: .regular, token: { "demo" })
    defer { store.stop() }
    let day = try #require(store.ledger.playDays.first)
    _ = try SelfExercisePicker(store: store, request: .start).inspect().find(ExercisePicker.self)
    await store.play(day)
    let workout = try #require(store.active)
    let move = try #require(workout.exercises.first)
    let row = try #require(move.sets.first)
    #expect(row.suggested && row.warmup && row.rpe == nil)
    _ = try SelfLiveCard(store: store, workout: workout).inspect().find(text: selfText("home.back"))
    let cell = SelfCell(id: row.id, weight: true)
    let pad = SelfPad(
      store: store, move: move, row: row, cell: cell, selection: .constant(cell),
      input: .constant(nil))
    for line in selfText("workout.fillDown").split(separator: " ") {
      _ = try pad.inspect().find(text: String(line))
    }
    let dialog = SelfFinishDialog(count: workout.sets.count, cancel: {}, complete: { _ in })
    _ = try dialog.inspect().find(text: selfText("finish.always"))
    let past = try #require(store.ledger.history.first)
    _ = try SelfDayDetail(store: store, day: past.day).inspect().find(SelfHistoryMove.self)
    let profile = SelfProfile(
      store: store, name: "Demo",
      plans: InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [:])),
      logs: InMemoryStudentTrainingLogRepository(), logout: {})
    _ = try profile.inspect().find(SelfModeRow.self)
  }
}

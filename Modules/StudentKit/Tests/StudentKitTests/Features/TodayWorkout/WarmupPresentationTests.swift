import CoreModels
import Foundation
import Testing
import ViewInspector

@testable import StudentKit

@Suite @MainActor struct WarmupPresentationTests {
  let chinese = Locale(identifier: "zh-Hans")
  let english = Locale(identifier: "en")
  let traditional = Locale(identifier: "zh-Hant")
  let warmup = PreTrainingWarmup(sections: [
    .init("通用", exercises: [.init("90/90 呼吸", volume: "5 次呼吸")]),
    .init(
      "激活",
      exercises: [
        .init("死虫", volume: "每侧", note: "收紧", nameEn: "Dead bug"),
        .init("鸟狗", note: "慢速"), .init("桥式"),
      ]),
  ])

  @Test func continuousNumbersDetailsAndAccessibility() {
    let items = WarmupPresentation(warmup, locale: chinese).rows
    #expect(items.map(\.number) == [1, 2, 3, 4])
    #expect(items.map(\.heading) == ["通用", "激活", nil, nil])
    #expect(items.map(\.detail) == ["5 次呼吸", "每侧 · 收紧", "慢速", ""])
    #expect(items[0].spoken == "1，90/90 呼吸，5 次呼吸")
    #expect(items[3].spoken == "4，桥式")
    #expect(WarmupPresentation(warmup, locale: english).rows[1].name == "Dead bug")
  }

  @Test func localizedEntryIntroAndFinishedState() {
    let plain = WarmupPresentation(warmup, locale: chinese)
    #expect(plain.spoken == "热身，4 项")
    #expect(plain.intro == "热身也是训练的一部分，热身做到位，\n正式组才能更好地发上力")
    #expect(plain.finishTitle == "热身完成")
    var finished = warmup
    finished.doneAt = .now
    #expect(WarmupPresentation(finished, locale: chinese).spoken == "热身，4 项，已完成")
    let hant = WarmupPresentation(finished, locale: traditional)
    #expect(hant.spoken == "熱身，4 項，已完成")
    #expect(hant.finishTitle == "熱身已完成")
    #expect(hant.intro == "熱身也是訓練的一部分，熱身做到位，\n正式組才能更好地發上力")
    let single = WarmupPresentation(.init(sections: [warmup.sections[0]]), locale: english)
    #expect(single.spoken == "Warm-up, 1 item")
    #expect(single.finishTitle == "Finish warm-up")
    let done = WarmupPresentation(finished, locale: english)
    #expect(done.spoken == "Warm-up, 4 items, Done")
    #expect(done.finishTitle == "Warm-up done")
  }
}

extension WarmupPresentationTests {
  @Test func showcaseRoutinesMatchPrototype() throws {
    let bench = try #require(StudentDemoSeed.showcaseWarmup(for: .bench))
    let squat = try #require(StudentDemoSeed.showcaseWarmup(for: .squat, doneAt: .now))
    #expect(bench.count == 13)
    #expect(bench.doneAt == nil)
    #expect(squat.doneAt != nil)
    #expect(squat.count == 20)
    #expect(squat.sections.map(\.title) == ["呼吸与腹内压", "灵活度", "激活", "杠上"])
    let end = try #require(WarmupPresentation(squat, locale: chinese).rows.last)
    #expect(end.number == 20)
    #expect(end.name == "早安式")
    #expect(end.detail == "1 组 × 10 · 空杆")
    #expect(StudentDemoSeed.showcaseWarmup(for: .deadlift) == nil)
  }
}

extension WarmupPresentationTests {
  private func sheet(for day: StudentPlanDay, model: TodayWorkoutViewModel? = nil)
    -> AllDaySheetView
  {
    AllDaySheetView(
      presentation: .init(
        day: day, drafts: TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []),
        references: [:], started: true),
      viewModel: model, editable: false, today: day.date, onVideo: { _ in }, onNote: { _ in })
  }

  @Test func noWarmupRestAndHistoryKeepOriginalSummary() throws {
    let day = StudentDemoSeed.makePlanView().days[0]
    #expect(try sheet(for: day).inspect().findAll(WarmupEntry.self).isEmpty)
    let rest = StudentPlanDay(id: UUID(), date: day.date, warmup: warmup, exercises: [])
    #expect(try sheet(for: rest).inspect().findAll(WarmupEntry.self).isEmpty)
    var done = day
    done.warmup = warmup
    done.warmup?.doneAt = .now
    let entry = try sheet(for: done).inspect().find(WarmupEntry.self).actualView()
    #expect(entry.presentation.done)
  }

  @Test func entryAndFinishDoNotChangeProgressTimerOrSetSync() async throws {
    let student = UUID()
    let base = StudentDemoSeed.makePlanView()
    let exercise = try #require(base.days[2].exercises.first)
    let prescription = StudentPlanExercise(
      id: exercise.id, exercise: exercise.exercise, sequenceIndex: 0,
      prescribedSets: (0..<14).map {
        PrescribedSet(id: UUID(), setIndex: $0, weightKg: 100, reps: 5)
      })
    let plan = base.updatingDates { original in
      if original.id == base.days[2].id {
        return StudentPlanDay(
          id: original.id, weekNumber: original.weekNumber, dayOfWeek: original.dayOfWeek,
          date: original.date, warmup: warmup, exercises: [prescription])
      }
      var day = original
      day.warmup = warmup
      return day
    }
    let day = plan.days[2]
    let plans = InMemoryStudentPlanRepository(store: TestStudentPlanStore(seed: [student: plan]))
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) { _ in
      throw URLError(.notConnectedToInternet)
    }
    let model = TodayWorkoutViewModel(
      plans: plans, logs: InMemoryStudentTrainingLogRepository(), setSyncQueue: queue)
    await model.load(dayID: day.id, studentID: student, preloadedPlan: plan)
    let before = TrainingSetProgress(model.currentDrafts ?? [])
    #expect(before.total == 14 && before.done == 0)
    let entry = try sheet(for: day, model: model).inspect().find(WarmupEntry.self)
    #expect(try !entry.actualView().presentation.done)
    try entry.find(ViewType.Button.self).tap()
    let route = try #require(model.warmupRoute)
    let page = WarmupPage(presentation: .init(warmup), finish: model.finishWarmup)
    try page.inspect().find(FinishTrainingButton.self).find(ViewType.Button.self).tap()
    #expect(model.warmupRoute == nil)
    let returned = try sheet(for: day, model: model).inspect().find(WarmupEntry.self).actualView()
    #expect(returned.presentation.done)
    let readOnly = WarmupPage(presentation: returned.presentation, finish: model.finishWarmup)
    #expect(try readOnly.inspect().findAll(ViewType.Button.self).isEmpty)
    #expect(route.dayID == day.id)
    await model.warmups?.worker?.value
    model.applyPlanProjection(plan)
    #expect(model.warmup(for: day)?.doneAt != nil)
    #expect(model.warmup(for: plan.days[3])?.doneAt == nil)
    #expect(TrainingSetProgress(model.currentDrafts ?? []) == before)
    #expect(model.currentDay?.completedAt == nil)
    #expect(model.completionPhase == nil)
    #expect(model.restTimer == nil)
    #expect(queue.pendingCount == 0 && queue.completionGate.pendingDays.isEmpty)
  }
}

extension WarmupPresentationTests {
  @Test func templateRefreshChangesOnlyUnfrozenAndRemovesOldEntry() async throws {
    let student = UUID()
    let base = StudentDemoSeed.makePlanView()
    let plan = base.updatingDates { original in
      var day = original
      day.warmup = warmup
      if day.completedAt != nil { day.warmup?.doneAt = .now }
      return day
    }
    let store = TestStudentPlanStore(seed: [student: plan])
    let model = TodayWorkoutViewModel(
      plans: InMemoryStudentPlanRepository(store: store),
      logs: InMemoryStudentTrainingLogRepository())
    let day = plan.days[2]
    await model.load(dayID: day.id, studentID: student, preloadedPlan: plan)
    let changed = plan.updatingDates { original in
      var copy = original
      if original.completedAt == nil {
        copy.warmup = StudentDemoSeed.showcaseWarmup(for: .bench)
      }
      return copy
    }
    await store.savePublishedProjection(changed, forStudent: student)
    await model.refreshCurrentPlan(dayID: day.id, studentID: student)
    #expect(model.warmup(for: day)?.count == 13)
    #expect(model.warmup(for: plan.days[0]) == plan.days[0].warmup)
    model.applyPlanProjection(base)
    #expect(try sheet(for: day, model: model).inspect().findAll(WarmupEntry.self).isEmpty)
  }

  @Test func longCoachTextStaysIntact() {
    let template = String(repeating: "名", count: 60)
    let heading = String(repeating: "头", count: 40)
    let note = String(repeating: "注", count: 120)
    let routine = PreTrainingWarmup(sections: [
      .init(template, exercises: [.init("鸟狗")]),
      .init(heading, exercises: [.init("死虫", note: note)]),
    ])
    let rows = WarmupPresentation(routine).rows
    #expect(rows.map(\.heading) == [template, heading])
    #expect(rows.last?.detail == note)
  }
}

import CoreModels
import Foundation
import RepositoryContracts
import Testing

@testable import StudentKit

extension PlanNoticeSessionTests {
  @Test func offlineTrainingAcceptsDismissedWeekEvenAfterRename() async throws {
    let name = "PlanNoticeTests-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let request = binding()
    let store = PlanNoticeStore(defaults: defaults)
    let session = PlanNoticeSession(store: store)
    session.connect(studentID: student, request: request)
    let id = UUID()
    let fourth = StudentPlanDay(id: UUID(), weekNumber: 4, date: .now, exercises: [])
    let fifth = StudentPlanDay(id: UUID(), weekNumber: 5, date: .now, exercises: [])
    let sixth = StudentPlanDay(id: UUID(), weekNumber: 6, date: .now, exercises: [])
    func plan(_ days: [StudentPlanDay], name: String = "Plan") -> PlanNotice.Plan {
      .init(
        id: id, name: name, status: .current, days: days,
        updatedAt: name == "Plan" ? .distantPast : .distantFuture)
    }
    session.receive([plan([fourth])], hasHistory: true)
    session.receive([plan([fourth, fifth])], hasHistory: true)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented?.days == [fifth])
    session.dismiss()
    session.invalidate()
    let key = "meetpr.planNotice.\(student).\(request.id)"
    #expect(store[key]?[id]?.last?.week == 4)
    let log = StudentSetLog(
      id: UUID(), studentID: student, planExerciseID: UUID(), setIndex: 0,
      loggedAt: .now, weightKg: 60, reps: 1, completed: true)
    session.recorded(log, binding: request.id)
    #expect(store[key]?[id]?.last?.week == 5)
    let cold = PlanNoticeSession(store: PlanNoticeStore(defaults: defaults))
    cold.connect(studentID: student, request: request)
    cold.receive([plan([fourth, fifth], name: "Renamed")], hasHistory: true)
    _ = await cold.presentIfNeeded(eligible: true)
    #expect(cold.presented == nil)
    cold.receive([plan([fourth, fifth, sixth])], hasHistory: true)
    _ = await cold.presentIfNeeded(eligible: true)
    #expect(cold.presented?.days == [sixth])
  }

  @Test func offlineTrainingNeverAcceptsAnUnseenCycle() async {
    let request = binding()
    let store = PlanNoticeStore(defaults: nil)
    let session = PlanNoticeSession(store: store)
    session.connect(studentID: student, request: request)
    let day = StudentPlanDay(id: UUID(), date: .now, exercises: [])
    let first = PlanNotice.Plan(id: UUID(), name: "Current", status: .current, days: [day])
    session.receive([first], hasHistory: true)
    session.invalidate()
    let next = PlanNotice.Plan(
      id: UUID(), name: "Next", status: .upcoming, days: [day], updatedAt: .distantPast)
    session.acceptAll(studentID: student, binding: request.id)
    session.receive([first, next], hasHistory: true)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented?.planID == next.id)
  }

  @Test func firstOfflineTrainingSurvivesRelaunchBeforeHistorySyncs() async throws {
    let name = "PlanNoticeTests-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let request = binding()
    let store = PlanNoticeStore(defaults: defaults)
    let session = PlanNoticeSession(store: store)
    session.connect(studentID: student, request: request)
    session.acceptAll(studentID: student, binding: request.id)
    let key = "meetpr.planNotice.\(student).\(request.id)"
    #expect(store[key] == nil)
    let cold = PlanNoticeSession(store: PlanNoticeStore(defaults: defaults))
    cold.connect(studentID: student, request: request)
    let day = StudentPlanDay(id: UUID(), weekNumber: 4, date: .now, exercises: [])
    let edited = PlanNotice.Plan(
      id: UUID(), name: "Renamed", status: .current, days: [day], updatedAt: .distantFuture)
    cold.receive([edited], hasHistory: false)
    _ = await cold.presentIfNeeded(eligible: true)
    #expect(cold.presented == nil)
    #expect(store[key]?[edited.id]?.last == PlanNotice.Position(day))
  }

  @Test func deletionLowersKnownTailBeforeAnOfflineResult() async {
    let request = binding()
    let store = PlanNoticeStore(defaults: nil)
    let session = PlanNoticeSession(store: store)
    session.connect(studentID: student, request: request)
    let id = UUID()
    let fourth = StudentPlanDay(id: UUID(), weekNumber: 4, date: .now, exercises: [])
    let sixth = StudentPlanDay(id: UUID(), weekNumber: 6, date: .now, exercises: [])
    let short = PlanNotice.Plan(id: id, name: "Plan", status: .current, days: [fourth])
    let full = PlanNotice.Plan(
      id: id, name: "Plan", status: .current, days: [fourth, sixth], updatedAt: .distantPast)
    session.receive([short], hasHistory: true)
    session.receive([full], hasHistory: true)
    session.receive([short], hasHistory: true)
    session.invalidate()
    session.acceptAll(studentID: student, binding: request.id)
    session.receive([full], hasHistory: true)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented?.days == [sixth])
  }
}

extension HandoffWorkoutRepository {
  fileprivate func publish(_ third: StudentPlanView) {
    additionalPlan = third
    let entry = StudentPlanHandoff.Entry(
      id: third.cycleID, name: "C", weeks: 1, completedTrainingDays: 0,
      totalTrainingDays: third.days.count, status: .upcoming)
    current.handoff = StudentPlanHandoff(
      currentPlanID: current.cycleID, plans: (current.handoff?.plans ?? []) + [entry])
  }
}

extension PlanNoticeSessionTests {
  @Test(arguments: [false, true])
  func foregroundRefreshUpdatesPagingWithoutLeavingBrowsedPlan(past: Bool) async throws {
    let now = Date()
    let firstDay = StudentAddedTestPlan.unsettledDemo().days[0]
    let repository = pagingRepository(firstDay: firstDay, past: past, now: now)
    if past { await repository.advance() }
    let model = TodayWorkoutViewModel(
      plans: repository, logs: InMemoryStudentTrainingLogRepository(completeHistory: true))
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    session.connect(studentID: student, request: binding())
    session.acceptAll(studentID: student, binding: session.request?.id)
    model.planNotices = session
    await model.load(dayID: nil, studentID: student)
    await model.browseAdjacentPlan(forward: !past)
    let selected = try #require(model.currentDay)
    let displayed = try #require(model.displayedPlan)
    #expect(displayed.cycleID == (past ? repository.original.cycleID : repository.upcoming.cycleID))
    #expect(!model.pastDayIsReadOnly)
    #expect(model.canWrite(selected) == !past)
    #expect(model.currentDrafts?.first.map { model.canWriteRow($0) } == true)
    #expect(FlexibleTrainingDay.canUndo(selected.id, days: model.planDays, now: now) == past)
    let third = StudentPlanView(
      cycleID: UUID(), weekIndex: 1, startDate: now,
      days: [StudentPlanDay(id: UUID(), date: now, exercises: firstDay.exercises)])
    await repository.publish(third)
    session.invalidate()
    session.returnFromBackground(now: now)
    await model.refreshCurrentPlanIfAllowed(dayID: selected.id, studentID: student, at: now)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented?.planID == third.cycleID)
    #expect(model.displayedPlan == displayed)
    #expect(model.currentDay == selected)
    #expect(!model.pastDayIsReadOnly)
    #expect(model.canWrite(selected) == !past)
    #expect(model.currentDrafts?.first.map { model.canWriteRow($0) } == true)
    #expect(model.isPreviewingPlan == !past)
    #expect(FlexibleTrainingDay.canUndo(selected.id, days: model.planDays, now: now) == past)
    session.accept()
    if past { await model.browseAdjacentPlan(forward: true) }
    #expect(model.adjacentPlan(forward: true)?.id == third.cycleID)
    await model.browseAdjacentPlan(forward: true)
    #expect(model.currentDay?.id == third.days.first?.id)
  }

  private func pagingRepository(firstDay: StudentPlanDay, past: Bool, now: Date)
    -> HandoffWorkoutRepository
  {
    let last = firstDay.replacingCompletion(
      completedAt: now.addingTimeInterval(-172800), source: "manual")
    var first = StudentPlanView(
      cycleID: UUID(), weekIndex: 1, startDate: firstDay.date, days: [past ? last : firstDay])
    let second = HandoffWorkoutFixture().upcoming
    first.handoff = StudentPlanHandoff(
      currentPlanID: first.cycleID,
      plans: [
        .init(
          id: first.cycleID, name: "A", weeks: 1, completedTrainingDays: 0,
          totalTrainingDays: 1, status: .current),
        .init(
          id: second.cycleID, name: "B", weeks: 5, completedTrainingDays: 0,
          totalTrainingDays: second.days.count, status: .upcoming),
      ])
    return HandoffWorkoutRepository(current: first, upcoming: second)
  }
}

extension HandoffWorkoutRepository {
  fileprivate func publishAfterFinishingCurrent() {
    current = upcoming
    current.handoff = StudentPlanHandoff(
      currentPlanID: upcoming.cycleID,
      plans: [
        .init(
          id: original.cycleID, name: "A", weeks: 1, completedTrainingDays: 1,
          totalTrainingDays: 1, status: .past),
        .init(
          id: upcoming.cycleID, name: "B", weeks: 5, completedTrainingDays: 0,
          totalTrainingDays: upcoming.days.count, status: .current),
      ])
  }
}

extension PlanNoticeSessionTests {
  @Test(arguments: ["none", "beforeRefresh", "afterAccept"])
  func acceptedNextCyclePagesFromFinishedCurrentWithoutSwitchingEarly(pending: String) async throws
  {
    let now = Date()
    let day = StudentAddedTestPlan.unsettledDemo().days[0].replacingCompletion(
      completedAt: now, source: "manual")
    let first = finishedPlan(day)
    let second = HandoffWorkoutFixture().upcoming
    let repository = HandoffWorkoutRepository(current: first, upcoming: second)
    let queue = try SetSyncQueue(studentID: student, storage: MemorySetSyncStorage()) {
      .planned($0.plannedLog)
    }
    let model = TodayWorkoutViewModel(
      plans: repository, logs: InMemoryStudentTrainingLogRepository(completeHistory: true),
      setSyncQueue: queue)
    let session = PlanNoticeSession(store: PlanNoticeStore(defaults: nil))
    session.connect(studentID: student, request: binding())
    model.planNotices = session
    await model.load(dayID: day.id, studentID: student)
    #expect(model.adjacentPlan(forward: true) == nil)
    if pending == "beforeRefresh" { #expect(await model.commitSet(rowIndex: 0)) }
    let displayed = model.displayedPlan
    let selected = model.currentDay
    #expect(!model.pastDayIsReadOnly && model.canWrite(day))
    #expect(FlexibleTrainingDay.canUndo(day.id, days: model.planDays, now: now))
    session.invalidate()
    await repository.publishAfterFinishingCurrent()
    session.returnFromBackground(now: now)
    await model.refreshCurrentPlanIfAllowed(dayID: day.id, studentID: student, at: now)
    _ = await session.presentIfNeeded(eligible: true)
    #expect(session.presented?.planID == second.cycleID)
    session.accept()
    #expect(model.displayedPlan == displayed)
    #expect(model.currentDay == selected)
    #expect(!model.browsingPastPlan && !model.pastDayIsReadOnly && model.canWrite(day))
    #expect(FlexibleTrainingDay.canUndo(day.id, days: model.planDays, now: now))
    if pending == "afterAccept" { #expect(await model.commitSet(rowIndex: 0)) }
    if pending != "none" {
      #expect(queue.pendingCount == 1)
      #expect(model.handoff?.currentPlanID == first.cycleID)
      await model.enterTraining()
      #expect(model.currentDay == selected)
      await model.browseAdjacentPlan(forward: true)
      #expect(model.planProjection?.cycleID == first.cycleID)
      await model.returnToCurrentPlan()
      #expect(model.planProjection?.cycleID == first.cycleID)
      #expect(model.currentDay?.id == day.id)
      await queue.drain()
      #expect(queue.pendingCount == 0)
    }
    try await verifyPagingToPublishedCycle(model, second: second, oldDay: day, queue: queue)
  }

  private func finishedPlan(_ day: StudentPlanDay) -> StudentPlanView {
    let id = UUID()
    let entry = StudentPlanHandoff.Entry(
      id: id, name: "A", weeks: 1, completedTrainingDays: 1, totalTrainingDays: 1, status: .current)
    return StudentPlanView(
      cycleID: id, handoff: .init(currentPlanID: id, plans: [entry]),
      weekIndex: 1, startDate: day.date, days: [day])
  }

  private func verifyPagingToPublishedCycle(
    _ model: TodayWorkoutViewModel, second: StudentPlanView, oldDay: StudentPlanDay,
    queue: SetSyncQueue
  ) async throws {
    #expect(model.adjacentPlan(forward: true)?.id == second.cycleID)
    await model.browseAdjacentPlan(forward: true)
    try #require(model.planProjection?.cycleID == second.cycleID)
    #expect(model.currentDay?.id == second.days.first?.id)
    #expect(!model.isPreviewingPlan && !model.browsingPastPlan)
    #expect(await model.commitSet(rowIndex: 0))
    #expect(queue.pendingCount == 1)
    await model.browseAdjacentPlan(forward: false)
    #expect(model.currentDay?.id == oldDay.id)
    // A day finished today stays correctable today, also after its cycle ends.
    #expect(model.browsingPastPlan && !model.pastDayIsReadOnly && model.canWrite(oldDay))
    await model.returnToCurrentPlan()
    #expect(model.planProjection?.cycleID == second.cycleID)
    #expect(!model.browsingPastPlan && !model.isPreviewingPlan)
  }
}

extension PlanNoticeSessionTests {
  @Test(arguments: ["edited", "checked", "before", "deleting", "filled", "draft", "uploaded"])
  func restoredSetsCountFromBindingDayOnly(kind: String) async throws {
    let fixture = HandoffWorkoutFixture()
    let day = try #require(fixture.current.days.last)
    let storage = MemorySetSyncStorage()
    let previous = try SetSyncQueue(studentID: student, storage: storage) {
      .planned($0.plannedLog)
    }
    let midnight = WorkoutDatePolicy.deviceCalendar.startOfDay(
      for: Date(timeIntervalSince1970: 864000))
    let recorded = midnight.addingTimeInterval(kind == "before" ? -1 : 12 * 3600)
    var draft = try #require(TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []).first)
    draft.actualWeight = 65
    draft.completed = kind == "checked" || kind == "filled"
    if kind == "filled" { draft.filledBy = "hold" }
    if kind == "deleting" { draft.loggedSetID = UUID() }
    if kind == "draft" {
      try previous.storeDraft(dayID: day.id, trainingDate: day.date, draft: draft)
    } else {
      try previous.enqueue(
        dayID: day.id, trainingDate: day.date, draft: draft, recordedAt: recorded,
        deleting: kind == "deleting")
    }
    let restored = try SetSyncQueue(studentID: student, storage: storage) {
      .planned($0.plannedLog)
    }
    #expect(restored.pendingCount == (kind == "draft" ? 0 : 1))
    if kind == "uploaded" {
      await restored.drain()
      #expect(restored.pendingCount == 0)
    }
    try await verifyRestoredHistory(
      fixture, queue: restored, boundAt: midnight.addingTimeInterval(18 * 3600),
      silent: ["edited", "checked", "uploaded"].contains(kind))
  }

  @Test(arguments: ["pending", "uploaded", "before"])
  func restoredCompletionCountsEvenIfUploadedBeforeNotice(kind: String) async throws {
    let fixture = HandoffWorkoutFixture()
    let day = try #require(fixture.current.days.last)
    let storage = MemorySetSyncStorage()
    let previous = try SetSyncQueue(studentID: student, storage: storage) {
      .planned($0.plannedLog)
    }
    try previous.completionGate.request(dayID: day.id)
    let restored = try SetSyncQueue(studentID: student, storage: storage) {
      .planned($0.plannedLog)
    }
    let gate = restored.completionGate
    #expect(gate.pendingDays == [day.id])
    let midnight = WorkoutDatePolicy.deviceCalendar.startOfDay(for: gate.requestedAt(dayID: day.id))
    if kind == "uploaded" {
      _ = try await gate.completeIfReady(dayID: day.id, setsSynced: true, videosDelivered: true) {
        PlanDayCompletion(
          id: UUID(), dayID: day.id, studentID: student, source: "manual", completedAt: .now)
      }
      #expect(gate.pendingDays.isEmpty)
    }
    try await verifyRestoredHistory(
      fixture, queue: restored, boundAt: midnight.addingTimeInterval(kind == "before" ? 172800 : 0),
      silent: kind != "before")
  }

  private func verifyRestoredHistory(
    _ fixture: HandoffWorkoutFixture, queue: SetSyncQueue, boundAt: Date, silent: Bool
  ) async throws {
    let repository = NoticeRepository(fixture: fixture)
    await repository.clearCompletions()
    let request = BindRequest(
      id: UUID(), studentId: student, coachId: coach, status: .accepted,
      submittedAt: boundAt, respondedAt: boundAt, expiredAt: .distantFuture)
    let store = PlanNoticeStore(defaults: nil)
    let session = PlanNoticeSession(store: store)
    session.connect(studentID: student, request: request)
    let model = TodayWorkoutViewModel(
      plans: repository, logs: InMemoryStudentTrainingLogRepository(completeHistory: true),
      setSyncQueue: queue)
    model.planNotices = session
    let day = try #require(fixture.current.days.last)
    await model.load(dayID: day.id, studentID: student)
    await model.refreshCurrentPlan(dayID: day.id, studentID: student)
    #expect(session.ready)
    _ = await session.presentIfNeeded(eligible: true)
    let record = try #require(store["meetpr.planNotice.\(student).\(request.id)"])
    let id = fixture.current.cycleID
    if silent {
      #expect(session.presented == nil)
      #expect(record[id]?.last == PlanNotice.Position(day))
    } else {
      #expect(session.presented?.planID == id)
      #expect(record[id] == nil)
    }
  }
}

import CoreModels
import Foundation
import Observation
import RepositoryContracts

@MainActor
final class PlanNoticeStore {
  struct State: Codable, Equatable {
    var record: PlanNotice.Record?
    var known: PlanNotice.Record = [:]
    var trainedBeforeSetup = false
  }

  private let defaults: UserDefaults?
  private var memory: [String: State] = [:]

  init(defaults: UserDefaults?) {
    self.defaults = defaults
  }

  subscript(state key: String) -> State {
    get {
      guard let defaults else { return memory[key] ?? State() }
      guard let data = defaults.data(forKey: key) else { return State() }
      return (try? JSONDecoder().decode(State.self, from: data)) ?? State()
    }
    set {
      guard let defaults else {
        memory[key] = newValue
        return
      }
      if let data = try? JSONEncoder().encode(newValue) {
        defaults.set(data, forKey: key)
      }
    }
  }

  subscript(key: String) -> PlanNotice.Record? {
    get { self[state: key].record }
    set { self[state: key].record = newValue }
  }
}

@MainActor @Observable
final class PlanNoticeSession {
  private let store: PlanNoticeStore
  private let demo: PlanNoticeDemo?
  private(set) var request: BindRequest?
  private(set) var presented: PlanNotice?
  private(set) var toast: PlanNotice?
  private(set) var revision = 0
  private var dismissed: PlanNotice.Record = [:]
  private var dismissalDay: Date?
  private var consumed = false
  private(set) var ready = false
  private var plans: [PlanNotice.Plan] = []
  private struct Version: Hashable {
    let id: UUID
    let updatedAt: Date?
    let count: Int
  }
  @ObservationIgnored private var details: [Version: Task<[StudentPlanDay]?, Never>] = [:]
  private var key: String? {
    request.map { "meetpr.planNotice.\($0.studentId).\($0.id)" }
  }

  init(store: PlanNoticeStore) {
    self.store = store
    self.demo = nil
  }

  init(demo: PlanNoticeDemo?) {
    self.store = PlanNoticeStore(defaults: demo == nil ? .standard : nil)
    self.demo = demo
  }

  func connect(studentID: UUID, request: BindRequest?) {
    if let demo {
      guard self.request == nil else { return }
      self.request = BindRequest(
        id: UUID(), studentId: studentID, coachId: StudentDemoSeed.coachID,
        coachDisplayName: "陈教练", status: .accepted, submittedAt: .distantPast,
        expiredAt: .distantPast)
      demo.prepare(in: self, studentID: studentID)
      return
    }
    let previous = key
    self.request =
      request?.studentId == studentID && request?.status == .accepted && request?.endedAt == nil
      ? request : nil
    guard previous != key else { return }
    invalidate()
    consumed = false
    toast = nil
    dismissed = [:]
    dismissalDay = nil
    for task in details.values { task.cancel() }
    details = [:]
  }

  func invalidate() {
    guard demo == nil else { return }
    ready = false
    plans = []
    presented = nil
    revision += 1
  }

  func receive(
    _ load: WorkoutPlanLoad, records: StudentWorkoutLogs?, restoredTraining: Date? = nil,
    repository: any StudentPlanRepository
  ) async {
    guard demo == nil, let request, let key, let plan = load.plan, load.isFresh else { return }
    invalidate()
    let generation = revision
    let entries = load.entries(for: request)
    let completeHistory = records?.isAuthoritative == true && records?.isCompleteLedger == true
    guard !entries.isEmpty else {
      // Leave the first receipt uninitialized so the first applicable plan still checks history.
      ready = completeHistory && load.canTrustEmptyEntries(for: request)
      return
    }
    let saved = store[key]
    guard saved != nil || completeHistory else { return }
    let history =
      request.firstRun?.hasSettledDay == true
      || entries.contains { $0.completedTrainingDays > 0 }
      || records?.hasTraining(
        since: request.respondedAt, studentID: request.studentId, restored: restoredTraining)
        == true
    var batch: [PlanNotice.Plan] = []
    for entry in entries where entry.status != .past {
      let publication = load.publications[entry.id]
      let days: [StudentPlanDay]
      if entry.id == plan.cycleID {
        guard plan.handoffDayCount == entry.totalTrainingDays else { return }
        days = plan.days
      } else if entry.totalTrainingDays == 0, saved?[entry.id]?.last == nil {
        days = []
      } else {
        if let prior = saved?[entry.id], prior.count == entry.totalTrainingDays,
          prior.updatedAt == publication?.updatedAt
        {
          continue
        }
        let version = Version(
          id: entry.id, updatedAt: publication?.updatedAt, count: entry.totalTrainingDays)
        guard
          let fetched = await detail(
            version, load: load, repository: repository, studentID: request.studentId),
          revision == generation, !Task.isCancelled
        else { return }
        days = fetched
      }
      batch.append(
        .init(
          id: entry.id, name: entry.name, status: entry.status, days: days,
          updatedAt: publication?.updatedAt))
    }
    receive(batch, hasHistory: history)
  }

  // Overlapping refreshes share the same request. Only successful versions are reusable.
  private func detail(
    _ version: Version, load: WorkoutPlanLoad, repository: any StudentPlanRepository,
    studentID: UUID
  ) async -> [StudentPlanDay]? {
    if let task = details[version] { return await task.value }
    let task = Task<[StudentPlanDay]?, Never> {
      let plan: StudentPlanView?
      if let backend = repository as? BackendStudentPlanRepository {
        plan = try? await backend.freshPlan(
          id: version.id, studentID: studentID, matching: load.publications[version.id])
      } else {
        plan = try? await repository.fetchPlan(id: version.id, studentID: studentID)
      }
      guard let plan, plan.cycleID == version.id, plan.handoffDayCount == version.count else {
        return nil
      }
      return plan.days
    }
    details[version] = task
    let days = await task.value
    if days == nil, details[version] == task { details[version] = nil }
    return days
  }

  func receive(_ plans: [PlanNotice.Plan], hasHistory: Bool) {
    guard let key else { return }
    let saved = store[state: key]
    let result = PlanNotice.evaluate(
      record: saved.record, plans: plans, hasHistory: hasHistory || saved.trainedBeforeSetup)
    var updated = PlanNoticeStore.State(record: result.record, known: saved.known)
    for plan in plans {
      let tail = plan.days.map(PlanNotice.Position.init).max()
      let receipt = PlanNotice.Receipt(
        last: tail, count: plan.days.count, updatedAt: plan.updatedAt)
      if let tail, saved.known[plan.id]?.last.map({ $0 < tail }) ?? true { consumed = false }
      updated.known[plan.id] = receipt
      if let old = dismissed[plan.id]?.last, tail.map({ $0 < old }) ?? true {
        dismissed[plan.id] = receipt
      }
    }
    if updated != saved { store[state: key] = updated }
    ready = true
    self.plans = plans
    revision += 1
  }

  /// True reserves this safe presentation window, including after the user closes the card.
  func presentIfNeeded(eligible: Bool) async -> Bool {
    guard eligible else {
      presented = nil
      consumed = false
      return false
    }
    guard let key else { return false }
    if consumed || !ready { return true }
    presented = currentNotice(store[key] ?? [:])
    return presented != nil
  }

  private func currentNotice(_ record: PlanNotice.Record) -> PlanNotice? {
    let candidates = plans.filter { plan in
      guard let previous = dismissed[plan.id]?.last else { return true }
      return plan.days.contains { PlanNotice.Position($0) > previous }
    }
    return PlanNotice.evaluate(record: record, plans: candidates, hasHistory: false).notice
  }

  func dismiss(now: Date = .now, calendar: Calendar = WorkoutDatePolicy.deviceCalendar) {
    guard let presented else { return }
    dismissed[presented.planID] = presented.receipt
    dismissalDay = WorkoutDatePolicy.gymDayToday(now: now, calendar: calendar)
    self.presented = nil
    consumed = true
  }

  func returnFromBackground(now: Date, calendar: Calendar = WorkoutDatePolicy.deviceCalendar) {
    consumed = false
    let today = WorkoutDatePolicy.gymDayToday(now: now, calendar: calendar)
    if let dismissalDay, today > dismissalDay {
      dismissed = [:]
    }
  }

  func accept() {
    guard let key, let presented else { return }
    store[key]?[presented.planID] = presented.receipt
    dismissed[presented.planID] = nil
    toast = presented
    self.presented = nil
    consumed = true
  }

  func recorded(
    _ log: StudentSetLog, binding: UUID?,
    replacing row: TodayWorkoutSetRowDraft? = nil
  ) {
    guard log.filledBy == nil,
      row?.changesResult(completed: log.completed, failed: log.failed)
        ?? (log.completed || log.failed)
    else { return }
    acceptAll(studentID: log.studentID, binding: binding)
  }

  func acceptAll(studentID: UUID, binding: UUID?) {
    guard binding == request?.id, studentID == request?.studentId, let key else { return }
    var saved = store[state: key]
    if saved.record == nil {
      saved.trainedBeforeSetup = true
    } else {
      saved.record?.merge(saved.known) { _, latest in latest }
    }
    store[state: key] = saved
    guard ready else { return }
    dismissed = [:]
    dismissalDay = nil
    presented = nil
    revision += 1
  }

  func clearToast() { toast = nil }
}

extension WorkoutPlanLoad {
  fileprivate func canTrustEmptyEntries(for request: BindRequest) -> Bool {
    // Only firstPlan promises a published plan. The count also includes paused and completed ones.
    guard request.firstRun?.firstPlan == nil, request.respondedAt != nil,
      let plan, let handoff = plan.handoff, handoff.currentPlanID == plan.cycleID
    else { return false }
    return handoff.plans.allSatisfy { publications[$0.id]?.publishedAt != nil }
  }
}

extension StudentWorkoutLogs {
  fileprivate func hasTraining(since start: Date?, studentID: UUID, restored: Date?) -> Bool {
    guard let start else { return false }
    let firstDay = WorkoutDatePolicy.deviceCalendar.startOfDay(for: start)
    if let restored, restored >= firstDay { return true }
    return planned.contains {
      $0.studentID == studentID && $0.loggedAt >= firstDay && $0.filledBy == nil
    } || added.contains { $0.studentID == studentID && $0.loggedAt >= firstDay }
  }
}

extension StudentPlanView {
  // Only the handoff count omits approved days. Receipts still track every published position.
  fileprivate var handoffDayCount: Int {
    days.filter { $0.skip?.status != .approved }.count
  }
}

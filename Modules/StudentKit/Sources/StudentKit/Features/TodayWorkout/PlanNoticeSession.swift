import CoreModels
import Foundation
import Observation
import RepositoryContracts

@MainActor
final class PlanNoticeStore {
  private let defaults: UserDefaults?
  private var memory: [String: PlanNotice.Record] = [:]

  init(defaults: UserDefaults?) {
    self.defaults = defaults
  }

  subscript(key: String) -> PlanNotice.Record? {
    get {
      guard let defaults else { return memory[key] }
      guard let data = defaults.data(forKey: key) else { return nil }
      return try? JSONDecoder().decode(PlanNotice.Record.self, from: data)
    }
    set {
      guard let defaults else {
        memory[key] = newValue
        return
      }
      if let newValue, let data = try? JSONEncoder().encode(newValue) {
        defaults.set(data, forKey: key)
      }
    }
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
  private var seenTails: [UUID: PlanNotice.Position] = [:]
  private var seenUpcoming: [UUID: Int] = [:]
  private var plans: [PlanNotice.Plan] = []
  private var upcoming: [StudentPlanHandoff.Entry] = []
  private var source: WorkoutPlanLoad?
  private var repository: (any StudentPlanRepository)?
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
    seenTails = [:]
    seenUpcoming = [:]
  }

  func invalidate() {
    guard demo == nil else { return }
    ready = false
    plans = []
    upcoming = []
    source = nil
    repository = nil
    presented = nil
    revision += 1
  }

  func receive(
    _ load: WorkoutPlanLoad, records: StudentWorkoutLogs, repository: any StudentPlanRepository
  ) {
    guard demo == nil, let request, let key, let plan = load.plan, load.isFresh else { return }
    let entries = load.entries(for: request)
    guard !entries.isEmpty else { return }
    guard records.isAuthoritative || store[key] != nil else { return }
    let history =
      request.firstRun?.hasSettledDay == true
      || entries.contains { $0.completedTrainingDays > 0 }
      || records.hasTraining(since: request.respondedAt, studentID: request.studentId)
    let current = entries.filter { $0.id == plan.cycleID }
    guard current.allSatisfy({ $0.totalTrainingDays == plan.days.count }) else { return }
    self.repository = repository
    source = load
    upcoming = entries.filter { $0.status == .upcoming && $0.totalTrainingDays > 0 }
    if upcoming.contains(where: { $0.totalTrainingDays > seenUpcoming[$0.id, default: 0] }) {
      consumed = false
    }
    seenUpcoming = Dictionary(
      upcoming.map { ($0.id, $0.totalTrainingDays) }, uniquingKeysWith: max)
    let first = store[key] == nil
    receive(
      current.map {
        .init(
          id: $0.id, name: $0.name, status: .current, days: plan.days,
          updatedAt: load.publications[$0.id]?.updatedAt)
      }, hasHistory: history)
    if first { acceptSummaries(key: key) }
  }

  private func acceptSummaries(key: String) {
    var record = store[key] ?? [:]
    for entry in upcoming where !plans.contains(where: { $0.id == entry.id }) {
      let update = source?.publications[entry.id]?.updatedAt
      if let known = dismissed[entry.id], known.count == entry.totalTrainingDays,
        known.updatedAt == update
      {
        record[entry.id] = known
      } else if record[entry.id]?.count != entry.totalTrainingDays
        || record[entry.id]?.updatedAt != update
      {
        record[entry.id] = .init(
          last: nil, count: entry.totalTrainingDays, throughWeek: entry.weeks, updatedAt: update)
      }
    }
    if store[key] != record { store[key] = record }
  }

  func receive(_ plans: [PlanNotice.Plan], hasHistory: Bool) {
    guard let key else { return }
    let record = store[key]
    let result = PlanNotice.evaluate(record: record, plans: plans, hasHistory: hasHistory)
    if record != result.record { store[key] = result.record }
    for plan in plans {
      let tail = plan.days.map(PlanNotice.Position.init).max()
      if let tail, seenTails[plan.id].map({ $0 < tail }) ?? true { consumed = false }
      seenTails[plan.id] = tail
      if let old = dismissed[plan.id]?.last, tail.map({ $0 < old }) ?? true {
        dismissed[plan.id] = .init(last: tail, count: plan.days.count, updatedAt: plan.updatedAt)
      }
    }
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
    let generation = revision
    let record = store[key] ?? [:]
    var candidate = currentNotice(record)
    let available = upcoming.filter { entry in
      guard !plans.contains(where: { $0.id == entry.id }) else { return false }
      guard let prior = dismissed[entry.id] ?? record[entry.id] else { return true }
      return prior.count != entry.totalTrainingDays
        || prior.updatedAt != source?.publications[entry.id]?.updatedAt
    }
    let ordered =
      available.filter { record[$0.id] == nil } + available.filter { record[$0.id] != nil }
    for entry in ordered {
      if candidate?.kind == .new || (candidate != nil && record[entry.id] != nil) { break }
      guard let detail = try? await detail(for: entry),
        generation == revision, !Task.isCancelled, self.key == key
      else { return true }
      if let prior = dismissed[entry.id]?.last,
        let tail = detail.days.map(PlanNotice.Position.init).max(), tail <= prior
      {
        dismissed[entry.id] = .init(
          last: tail, count: entry.totalTrainingDays, updatedAt: detail.updatedAt)
      }
      plans.append(detail)
      let result = PlanNotice.evaluate(record: store[key], plans: [detail], hasHistory: false)
      if result.record != store[key] { store[key] = result.record }
      candidate = currentNotice(result.record)
    }
    presented = candidate
    return presented != nil
  }

  private func detail(for entry: StudentPlanHandoff.Entry) async throws -> PlanNotice.Plan? {
    guard let repository, let request else { return nil }
    let plan: StudentPlanView?
    if let backend = repository as? BackendStudentPlanRepository {
      plan = try await backend.freshPlan(id: entry.id, studentID: request.studentId)
    } else {
      plan = try await repository.fetchPlan(id: entry.id, studentID: request.studentId)
    }
    guard let plan, plan.cycleID == entry.id, plan.days.count == entry.totalTrainingDays
    else { return nil }
    return .init(
      id: entry.id, name: entry.name, status: .upcoming, days: plan.days,
      updatedAt: source?.publications[entry.id]?.updatedAt)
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

  func recorded(_ log: StudentSetLog, binding: UUID?) {
    guard log.filledBy == nil, log.completed || log.failed else { return }
    acceptAll(studentID: log.studentID, binding: binding)
  }

  func acceptAll(studentID: UUID, binding: UUID?) {
    guard binding == request?.id, studentID == request?.studentId, let key, ready else { return }
    let accepted = PlanNotice.evaluate(record: nil, plans: plans, hasHistory: true).record
    let updated = (store[key] ?? [:]).merging(accepted) { _, latest in latest }
    if store[key] != updated { store[key] = updated }
    acceptSummaries(key: key)
    dismissed = [:]
    dismissalDay = nil
    presented = nil
    revision += 1
  }

  func clearToast() { toast = nil }
}

extension StudentWorkoutLogs {
  fileprivate func hasTraining(since start: Date?, studentID: UUID) -> Bool {
    guard let start else { return false }
    return planned.contains {
      $0.studentID == studentID && $0.loggedAt >= start && $0.filledBy == nil
        && ($0.completed || $0.failed)
    }
      || added.contains {
        $0.studentID == studentID && $0.loggedAt >= start && ($0.completed || $0.failed)
      }
  }
}

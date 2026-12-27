import CoreModels
import Foundation
import Observation
import RepositoryContracts

@Observable
@MainActor
public final class TrainingHistoryViewModel {
  public enum State: Equatable, Sendable {
    case idle
    case loading
    case loaded(weeks: [HistoryWeek], logs: [StudentSetLog])
    case error(String)
  }

  public struct HistoryWeek: Equatable, Sendable, Identifiable {
    public let id: Int
    public let days: [StudentPlanDay]

    public init(id: Int, days: [StudentPlanDay]) {
      self.id = id
      self.days = days
    }
  }

  private(set) var addedLogs: [StudentAddedSetLog] = []
  private(set) var catalog: [Exercise] = []
  public private(set) var state: State = .idle

  private(set) var calendarData: StudentCalendarData?
  private let e1rm: (any E1RMRepository)?

  func estimates(studentID: UUID) async throws -> [E1RMHistoryPoint] {
    guard let e1rm else { return [] }
    var result = [E1RMHistoryPoint]()
    for family in LiftFamily.allCases {
      result += try await e1rm.fetchHistory(studentId: studentID, family: family)
    }
    return result
  }

  let personalHistoryOnly: Bool
  private let plans: any StudentPlanRepository
  private let logs: any StudentTrainingLogRepository
  private let now: @Sendable () -> Date

  public init(
    plans: any StudentPlanRepository,
    logs: any StudentTrainingLogRepository,
    personalHistoryOnly: Bool = false,
    e1rm: (any E1RMRepository)? = nil,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.personalHistoryOnly = personalHistoryOnly
    self.e1rm = e1rm
    self.plans = plans
    self.logs = logs
    self.now = now
  }

  public func load(studentID: UUID) async {
    await load(studentID: studentID, includeCalendar: false)
  }

  func load(studentID: UUID, includeCalendar: Bool) async {
    if includeCalendar { calendarData?.refreshToday(at: now()) }
    let isInitialLoad = state == .idle
    if isInitialLoad { state = .loading }
    do {
      let snapshot = try await historySnapshot(studentID: studentID)
      let (plan, days) = (snapshot.plan, snapshot.days)
      let weeks = Self.groupByWeek(days, startDate: plan?.startDate)
      let timestamp = now()
      let fetchedLogs = try await fetchHistory(studentID: studentID, days: days, at: timestamp)
      if let snapshotFailure = snapshot.failure, fetchedLogs.isEmpty && addedLogs.isEmpty {
        throw snapshotFailure
      }
      if includeCalendar || calendarData != nil {
        let cycles = try await additionalCycles(for: plan, studentID: studentID)
        calendarData = await StudentCalendarData.project(
          days: days, logs: fetchedLogs, added: addedLogs, catalog: catalog, now: timestamp,
          additionalCycles: cycles)
      }
      state = .loaded(weeks: weeks, logs: fetchedLogs)
    } catch {
      if includeCalendar, calendarData == nil, case .loaded(let weeks, let records) = state {
        calendarData = await StudentCalendarData.project(
          days: weeks.flatMap(\.days), logs: records, added: addedLogs, catalog: catalog, now: now()
        )
      }
      if error.isTaskCancellation {
        if isInitialLoad { state = .idle }
        return
      }
      if case .loaded = state { return }
      state = .error(error.localizedDescription)
    }
  }

  private struct HistorySnapshot {
    var plan: StudentPlanView?
    var days: [StudentPlanDay] = []
    var failure: (any Error)?
  }

  private func historySnapshot(studentID: UUID) async throws -> HistorySnapshot {
    guard !personalHistoryOnly else { return HistorySnapshot() }
    do {
      if let plan = try await plans.fetchCurrentPlan(studentID: studentID) {
        return HistorySnapshot(plan: plan, days: StudentPlanSequence.orderedDays(in: plan))
      }
      return HistorySnapshot(days: try await plans.fetchCycleDays(studentID: studentID))
    } catch {
      if error.isTaskCancellation { throw error }
      if case .loaded = state { throw error }
      // A first read may still have the student's numbered ledger without a plan.
      return HistorySnapshot(failure: error)
    }
  }

  private func fetchHistory(studentID: UUID, days: [StudentPlanDay], at timestamp: Date)
    async throws -> [StudentSetLog]
  {
    // Quick-log anchors the selected date at local noon, including records
    // saved before noon. Include that anchor without admitting tomorrow.
    let todayNoon =
      WorkoutDatePolicy.deviceCalendar.date(
        bySettingHour: 12, minute: 0, second: 0, of: timestamp
      ) ?? timestamp
    let fetchedLogs: [StudentSetLog]
    if let repository = logs as? any StudentAddedLogRepository {
      let all = try await repository.fetchHistoryLogs(
        studentID: studentID,
        in: Self.allHistoryStart...max(timestamp, todayNoon))
      fetchedLogs = all.planned
      if let reader = plans as? any ExerciseCatalogReading {
        do {
          catalog = try await reader.fetchExerciseCatalog()
        } catch {
          if error.isTaskCancellation { throw error }
          catalog = days.flatMap(\.exercises).map(\.exercise)
        }
      } else {
        catalog = days.flatMap(\.exercises).map(\.exercise)
      }
      addedLogs = all.added
    } else {
      fetchedLogs = try await logs.fetchLogs(
        studentID: studentID,
        in: Self.allHistoryStart...max(timestamp, todayNoon))
    }
    return fetchedLogs
  }

  // A missing snapshot must not hide the student's other recorded sessions.
  private func additionalCycles(for plan: StudentPlanView?, studentID: UUID) async throws
    -> [[StudentPlanDay]]
  {
    guard !personalHistoryOnly, let plan else { return [] }
    var visited: Set<UUID> = [plan.cycleID]
    var cycles: [[StudentPlanDay]] = []
    for entry in plan.handoff?.plans ?? [] where visited.insert(entry.id).inserted {
      do {
        if let snapshot = try await plans.fetchPlan(id: entry.id, studentID: studentID),
          snapshot.cycleID == entry.id
        {
          cycles.append(snapshot.days)
        }
      } catch {
        if error.isTaskCancellation { throw error }
      }
    }
    return cycles
  }

  /// Groups cycle days into plan weeks by date offset from the plan start.
  /// `fetchCycleDays` returns the whole cycle and days are training days (not a
  /// fixed 7/week), so index chunking would mis-group; bucket by elapsed weeks
  /// from the start date instead. No start date → a single fallback week.
  static func groupByWeek(_ days: [StudentPlanDay], startDate: Date?) -> [HistoryWeek] {
    guard let startDate else {
      return days.isEmpty ? [] : [HistoryWeek(id: 1, days: days)]
    }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? calendar.timeZone
    let base = calendar.startOfDay(for: startDate)
    let grouped = Dictionary(grouping: days) { day -> Int in
      let dayStart = calendar.startOfDay(for: day.scheduledDate)
      let elapsed = calendar.dateComponents([.day], from: base, to: dayStart).day ?? 0
      return max(0, elapsed) / 7 + 1
    }
    return grouped.keys.sorted().map { week in
      HistoryWeek(id: week, days: (grouped[week] ?? []).sorted { $0.date < $1.date })
    }
  }

  private static let allHistoryStart = Date(timeIntervalSince1970: 946_684_800)
}

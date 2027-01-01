import CoreModels
import Foundation

/// Read-only day index. Plan anchors are UTC date-only, records belong to local gym days.
struct StudentCalendarData: Sendable {
  let calendar: Calendar
  let sessions: [Date: [CalendarSession]]
  let moved: [Date: [CalendarSession]]
  private(set) var grid: WorkoutCalendarData<HistoryTarget>
  var today: Date { grid.today }
  let logs: [StudentSetLog]
  let added: [StudentAddedSetLog]
  let excludedEstimateLogs: Set<UUID>

  /// Keep indexing full-history logs and formatting set blocks off the main actor.
  static func project(
    days: [StudentPlanDay], logs: [StudentSetLog], added: [StudentAddedSetLog],
    catalog: [Exercise], now: Date, additionalCycles: [[StudentPlanDay]] = []
  ) async -> Self {
    Self(
      days: days, logs: logs, added: added, catalog: catalog, now: now,
      additionalCycles: additionalCycles)
  }

  init(
    days: [StudentPlanDay], logs: [StudentSetLog], added: [StudentAddedSetLog] = [],
    catalog: [Exercise] = [], now: Date = .now,
    calendar: Calendar = WorkoutDatePolicy.deviceCalendar, additionalCycles: [[StudentPlanDay]] = []
  ) {
    var local = calendar
    local.firstWeekday = 2
    self.calendar = local
    self.logs = logs
    self.added = added
    excludedEstimateLogs = Self.excludedEstimates(logs, added: added)
    let today = WorkoutDatePolicy.gymDayToday(now: now, calendar: local)
    let (ordered, ordinals) = Self.orderedDays(in: [days] + additionalCycles)
    let exercises = Dictionary(
      (catalog + ordered.flatMap(\.exercises).map(\.exercise)).map { ($0.id, $0) },
      uniquingKeysWith: { first, _ in first })
    var index = [Date: [CalendarSession]]()
    var links = [Date: [CalendarSession]]()
    var byExercise = Dictionary(grouping: logs, by: \.planExerciseID)
    var byDay = Dictionary(grouping: added, by: \.planDayID)
    for day in ordered {
      let components = PlanCalendarDayIdentity.utcCalendar.dateComponents(
        [.year, .month, .day], from: day.date)
      guard let scheduled = local.date(from: components) else { continue }
      var rows = [StudentSetLog]()
      var moves = Self.planMoves(day, byExercise: &byExercise, rows: &rows)
      let extra = byDay.removeValue(forKey: day.id) ?? []
      moves += Self.extraMoves(extra, exercises: exercises)
      let logged = rows.filter { !$0.assumed && $0.filledBy == nil }.max {
        $0.loggedAt < $1.loggedAt
      }
      let addedLog = extra.filter { !$0.assumed }.max { $0.loggedAt < $1.loggedAt }
      let finished = day.completedAt != nil || day.actualCompletionDate != nil
      let state: CalendarSession.State =
        finished ? .done : (logged != nil || addedLog != nil ? .active : .pending)
      let date =
        Self.actualDate(day.actualCompletionDate, calendar: local)
        ?? logged?.loggedDay(calendar: local)
        ?? addedLog.map { Self.gymDay($0, calendar: local) }
        ?? day.completedAt.map { StudentSetLog.gymDay(of: $0, calendar: local) } ?? scheduled
      let session = CalendarSession(
        id: day.id, date: date, day: day, number: ordinals[day.id],
        state: state, moves: moves)
      index[date, default: []].append(session)
      if scheduled != date { links[scheduled, default: []].append(session) }
    }

    Self.appendPersonalHistory(
      logs: byExercise.values.flatMap { $0 }, added: byDay.values.flatMap { $0 },
      exercises: exercises, calendar: local, index: &index)
    grid = .init(sessions: index, moved: links, today: today, calendar: local)
    sessions = index
    moved = links
  }

  mutating func refreshToday(at now: Date) {
    let date = WorkoutDatePolicy.gymDayToday(now: now, calendar: calendar)
    guard date != today else { return }
    grid = .init(days: grid.days, today: date, calendar: calendar)
  }

  private static func excludedEstimates(_ logs: [StudentSetLog], added: [StudentAddedSetLog])
    -> Set<UUID>
  {
    // Imported baselines are eligible under 053. Day-completion fills carry filledBy.
    return Set(
      logs.filter {
        $0.isWarmup || !$0.completed || $0.failed || $0.filledBy != nil
      }.map(\.id)
    ).union(added.filter { !$0.completed || $0.failed || $0.assumed }.map(\.id))
  }

  private static func orderedDays(in cycles: [[StudentPlanDay]]) -> ([StudentPlanDay], [UUID: Int])
  {
    var ordered = [StudentPlanDay]()
    var ordinals = [UUID: Int]()
    var seen = Set<UUID>()
    for cycle in cycles {
      let unique = cycle.filter { seen.insert($0.id).inserted }
      ordered += StudentPlanSequence(days: unique).orderedDays
      for week in Dictionary(grouping: unique, by: \.weekNumber).values {
        ordinals.merge(StudentPlanSequence.dayNumbers(inWeek: week)) { first, _ in first }
      }
    }
    return (ordered, ordinals)
  }

  private static func planMoves(
    _ day: StudentPlanDay, byExercise: inout [UUID: [StudentSetLog]], rows: inout [StudentSetLog]
  ) -> [CalendarMove] {
    var moves = [CalendarMove]()
    for entry in day.exercises.sorted(by: { $0.sequenceIndex < $1.sequenceIndex }) {
      let linked = byExercise.removeValue(forKey: entry.id) ?? []
      rows.append(contentsOf: linked)
      var actual = Dictionary(grouping: linked, by: \.setIndex)
      var sets = entry.prescribedSets.map { set in
        let match = actual.removeValue(forKey: set.setIndex)?.max { $0.loggedAt < $1.loggedAt }
        return CalendarSet(plan: set, log: match)
      }
      sets += actual.values.flatMap { $0 }.map {
        CalendarSet(
          plan: nil, log: $0, extraType: $0.setType(in: entry))
      }
      moves.append(
        CalendarMove(entry: entry, sets: sets))
    }
    return moves
  }

  private struct HistorySlot: Hashable {
    let date: Date
    let week: Int?
    let number: Int?
    let owner: UUID?
    let session: UUID?

    static func == (lhs: Self, rhs: Self) -> Bool {
      guard lhs.date == rhs.date else { return false }
      if lhs.session != nil || rhs.session != nil { return lhs.session == rhs.session }
      return lhs.week == rhs.week && lhs.number == rhs.number && lhs.owner == rhs.owner
    }

    func hash(into hasher: inout Hasher) {
      hasher.combine(date)
      hasher.combine(session)
      if session == nil {
        hasher.combine(week)
        hasher.combine(number)
        hasher.combine(owner)
      }
    }

    init(date: Date, week: Int?, number: Int?, session: UUID? = nil, owner: UUID? = nil) {
      self.session = session
      self.date = date
      self.week = number == nil ? nil : week
      self.number = week == nil ? nil : number
      self.owner = self.week == nil ? owner : nil
    }
  }

  private static func appendPersonalHistory(
    logs: [StudentSetLog], added: [StudentAddedSetLog], exercises: [UUID: Exercise],
    calendar: Calendar, index: inout [Date: [CalendarSession]]
  ) {
    // Includes older cycles and unbound students without fetching a former coach's plan.
    // Legacy added-only days retain their owner split. When planned rows lack
    // numbers, their extra sets must stay with the same daily bucket.
    let past = Dictionary(grouping: logs.filter { !$0.isWarmup }) {
      HistorySlot(
        date: $0.loggedDay(calendar: calendar), week: $0.planWeekNumber,
        number: $0.planDayNumber, session: $0.planSessionID)
    }
    let free = Dictionary(grouping: added) { log in
      let date = Self.gymDay(log, calendar: calendar)
      let daily = HistorySlot(date: date, week: nil, number: nil)
      return HistorySlot(
        date: date, week: log.planWeekNumber, number: log.planDayNumber, session: log.planSessionID,
        owner: past[daily] == nil ? log.planDayID : nil)
    }
    let slots = Set(past.keys).union(free.keys).sorted {
      ($0.date, $0.week ?? 0, $0.number ?? 0, ($0.session ?? $0.owner)?.uuidString ?? "")
        < ($1.date, $1.week ?? 0, $1.number ?? 0, ($1.session ?? $1.owner)?.uuidString ?? "")
    }
    for slot in slots {
      let date = slot.date
      let groups = Dictionary(grouping: past[slot] ?? [], by: \.planExerciseID)
      var moves = groups.map { key, logs in
        CalendarMove(
          id: key, exercise: logs.first?.exerciseID.flatMap { exercises[$0] },
          sets: logs.map { CalendarSet(plan: nil, log: $0) })
      }
      for owner in Dictionary(grouping: free[slot] ?? [], by: \.planDayID).values {
        moves += Self.extraMoves(owner, exercises: exercises)
      }
      moves.sort {
        ($0.sets.first?.timestamp ?? .distantPast, $0.id.uuidString) < (
          $1.sets.first?.timestamp ?? .distantPast, $1.id.uuidString
        )
      }
      guard let id = moves.first?.sets.first?.id else { continue }
      index[date, default: []].append(
        CalendarSession(
          id: id, date: date, day: nil, number: slot.number, state: .done,
          moves: moves, recordedWeek: slot.week))
    }
  }

  private static func actualDate(_ value: String?, calendar: Calendar) -> Date? {
    guard let value else { return nil }
    let parts = value.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
  }

  private static func gymDay(_ log: StudentAddedSetLog, calendar: Calendar) -> Date {
    actualDate(log.loggedDate, calendar: calendar)
      ?? StudentSetLog.gymDay(of: log.loggedAt, calendar: calendar)
  }

  private static func extraMoves(_ logs: [StudentAddedSetLog], exercises: [UUID: Exercise])
    -> [CalendarMove]
  {
    let grouped = Dictionary(grouping: logs, by: \.exerciseID)
    return grouped.map { key, group in
      // Two different workouts may include the same extra exercise and set index.
      let id = group.min { ($0.setIndex, $0.id.uuidString) < ($1.setIndex, $1.id.uuidString) }?.id
      return CalendarMove(
        id: id ?? key, exercise: exercises[key], isAdded: true,
        sets: group.map(CalendarSet.init(added:)))
    }.sorted {
      ($0.sets.first?.timestamp ?? .distantPast, $0.id.uuidString) < (
        $1.sets.first?.timestamp ?? .distantPast, $1.id.uuidString
      )
    }
  }
}

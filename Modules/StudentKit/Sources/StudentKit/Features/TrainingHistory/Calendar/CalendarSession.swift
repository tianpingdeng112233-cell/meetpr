import CoreModels
import Foundation

struct CalendarSet: Identifiable, Sendable {
  let id: UUID
  let index: Int
  let plan: PrescribedSet?
  let logID: UUID?
  let timestamp: Date?
  let weight: Decimal?
  let reps: Int?
  let rpe: Decimal?
  let actualRIR: Int?
  let completed: Bool
  let failed: Bool
  let assumed: Bool
  let imported: Bool
  let warmup: Bool

  init(plan: PrescribedSet?, log: StudentSetLog?) {
    id = log?.id ?? plan?.id ?? UUID()
    index = log?.setIndex ?? plan?.setIndex ?? 0
    self.plan = plan
    logID = log?.id
    timestamp = log?.isSyntheticLoggedAt == true ? nil : log?.loggedAt
    weight = log == nil ? plan?.weightKg : log?.weightKg
    reps = log == nil ? plan?.reps : log?.reps
    rpe = log == nil ? plan?.rpe : log?.rpe
    actualRIR = log?.actualRIR
    completed = log?.completed == true
    failed = log?.failed == true
    assumed = log?.assumed == true || log?.filledBy != nil
    imported = log?.assumed == true && log?.filledBy == nil
    warmup = log?.isWarmup == true || plan?.setType == .warmup
  }

  init(added: StudentAddedSetLog) {
    id = added.id
    index = added.setIndex
    plan = nil
    logID = added.id
    timestamp = added.loggedAt
    weight = added.weightKg
    reps = added.reps
    rpe = added.rpe
    actualRIR = added.actualRIR
    completed = added.completed
    failed = added.failed
    assumed = added.assumed
    imported = false
    warmup = false
  }

  var effortText: String {
    if let actualRIR { return "RIR \(actualRIR)" }
    return StudentFormatting.decimal(rpe)
  }

  var recorded: Bool { completed && !failed && !assumed && !warmup }
  var missed: Bool { failed || (completed && (reps ?? 0) < (plan?.reps ?? 0)) }
  var volume: Decimal { (weight ?? 0) * Decimal(reps ?? 0) }
  var loadText: String {
    if let weight { return StudentFormatting.decimal(weight) }
    if logID == nil, let intensity = plan?.intensity {
      return StudentFormatting.intensityText(intensity)
    }
    return "—"
  }
  var targetText: String {
    if let plan { return StudentFormatting.loadTypeReps(plan) }
    return reps.map(String.init) ?? "—"
  }
}

struct CalendarMove: Identifiable, Sendable {
  struct Block: Sendable {
    var count = 1
    let reps: String
    let weight: String
    var setsText: String { "\(count)×\(reps)" }
  }

  let id: UUID
  let name: String
  let note: String?
  let sets: [CalendarSet]
  let blocks: [Block]
  var completedCount: Int { sets.filter { $0.completed && !$0.failed && !$0.assumed }.count }
  var done: Bool { !sets.isEmpty && completedCount == sets.count }

  init(entry: StudentPlanExercise, sets: [CalendarSet]) {
    self.init(id: entry.id, exercise: entry.exercise, note: entry.historyNote(), sets: sets)
  }

  init(id: UUID, exercise: Exercise?, note: String? = nil, sets: [CalendarSet]) {
    self.id = id
    name =
      exercise.map { StudentExerciseName.display($0) } ?? StudentStrings.localized(.calendarAction)
    self.note = CoachNoteDisplay.text(note)
    self.sets = sets.filter { !$0.warmup }.sorted { $0.index < $1.index }
    var result = [Block]()
    for row in self.sets {
      let weight = row.loadText
      let reps = row.targetText
      if let last = result.last, last.weight == weight, last.reps == reps {
        result[result.count - 1].count += 1
      } else {
        result.append(Block(reps: reps, weight: weight))
      }
    }
    blocks = result
  }

  var shortName: String {
    guard name.count > 4 else { return name }
    if name.allSatisfy(\.isASCII) {
      let words = name.split(whereSeparator: \.isWhitespace)
      return words.count > 1
        ? String(words.prefix(5).compactMap(\.first)).uppercased() : String(name.prefix(5))
    }
    let short = name.replacing("坐姿", with: "").replacing("哑铃", with: "")
      .replacing("宽握罗马尼亚", with: "罗马").replacing("保加利亚", with: "保加")
      .replacing("长暂停", with: "暂停").replacing("弹力带", with: "弹带")
      .replacing("过顶臂屈伸", with: "过顶屈伸")
    return short.count <= 4 ? short : String(short.prefix(2)) + String(short.suffix(2))
  }
}

struct CalendarSession: Identifiable, Sendable {
  enum State: Sendable { case done, active, pending }
  let id: UUID
  let date: Date
  let day: StudentPlanDay?
  let number: Int?
  let state: State
  let moves: [CalendarMove]
  var sets: [CalendarSet] { moves.flatMap(\.sets) }
  var volume: Decimal { sets.filter(\.recorded).reduce(0) { $0 + $1.volume } }
  var minutes: Double? { Self.duration(sets, on: date, calendar: WorkoutDatePolicy.deviceCalendar) }
  var currentMove: UUID? { state == .active ? moves.first { !$0.done }?.id : nil }

  static func duration(_ sets: [CalendarSet], on date: Date, calendar: Calendar) -> Double? {
    let times = sets.filter { !$0.assumed && !$0.warmup && ($0.completed || $0.failed) }
      .compactMap(\.timestamp)
      .filter { StudentSetLog.gymDay(of: $0, calendar: calendar) == date }
    guard let first = times.min(), let last = times.max(), last > first,
      last.timeIntervalSince(first) < 86400
    else { return nil }
    return last.timeIntervalSince(first) / 60
  }
}

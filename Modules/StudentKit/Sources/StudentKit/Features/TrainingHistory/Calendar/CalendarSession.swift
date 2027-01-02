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
  /// What the log holds. A legacy failure single is hidden on screen but still counts.
  private let countedReps: Int?
  var setType = SetType.working
  let rpe: Decimal?
  let actualRIR: Int?
  let completed: Bool
  let failed: Bool
  let assumed: Bool
  let imported: Bool
  let warmup: Bool

  init(plan: PrescribedSet?, log: StudentSetLog?, extraType: SetType? = nil) {
    id = log?.id ?? plan?.id ?? UUID()
    index = log?.setIndex ?? plan?.setIndex ?? 0
    self.plan = plan
    logID = log?.id
    timestamp = log?.isSyntheticLoggedAt == true ? nil : log?.loggedAt
    weight = log == nil ? plan?.weightKg : log?.weightKg
    let type = plan?.setType ?? extraType ?? log?.setType() ?? .working
    setType = type
    reps =
      log == nil && type.isFailure ? nil : type.enteredReps(log == nil ? plan?.reps : log?.reps)
    countedReps = log?.reps ?? reps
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
    countedReps = added.reps
    rpe = added.rpe
    actualRIR = added.actualRIR
    completed = added.completed
    failed = added.failed
    assumed = added.assumed
    imported = false
    warmup = false
  }

  /// The recorded effort with its scale, for a set that has no weight to show.
  private var effortLabel: String? {
    if actualRIR != nil { return effortText }
    return rpe == nil ? nil : "RPE \(effortText)"
  }

  var effortText: String {
    if let actualRIR { return "RIR \(actualRIR)" }
    return StudentFormatting.decimal(rpe)
  }

  var recorded: Bool { completed && !failed && !assumed && !warmup }
  var missed: Bool {
    failed || (!setType.isFailure && completed && (reps ?? 0) < (plan?.reps ?? 0))
  }
  var volume: Decimal { (weight ?? 0) * Decimal(countedReps ?? 0) }
  var loadText: String {
    if let weight {
      return weight.formatted(.number.grouping(.never).precision(.fractionLength(0...1)))
    }
    if logID == nil, let intensity = plan?.intensity {
      return StudentFormatting.intensityText(intensity)
    }
    return "—"
  }
  var historyLoad: String {
    let bodyweight =
      plan?.isBodyweight == true ? StudentStrings.localized(.bodyweightShort) : nil
    if let weight {
      let load = UnitDisplay.weightText(kg: weight, unit: .kg)
      guard let bodyweight else { return load }
      return weight > 0 ? bodyweight + "+" + load : bodyweight
    }
    guard logID == nil, let plan else { return bodyweight ?? effortLabel ?? "—" }
    let intensity =
      StudentFormatting.percentageAnchorText(plan)
      ?? StudentFormatting.loadTypeIntensity(plan)
    func withEffort(_ load: String) -> String {
      [load, intensity].compactMap { $0 }.joined(separator: " · ")
    }
    if let range = plan.weightRange {
      let load = StudentFormatting.intensityText(.weightRange(range.lowerBound, range.upperBound))
      if case .weightRange = plan.intensity { return load }
      return withEffort(load)
    }
    if plan.usesAnchorWeight, let anchor = plan.pendingAnchorText(unit: .kg) {
      if let number = plan.refSetNumber, plan.refRowKey != nil {
        let ordinal = StudentStrings.replacing(.referenceSetNumber, values: [String(number)])
        let label =
          plan.refActualKg.map { value in
            StudentStrings.replacing(
              .referenceFrom,
              values: [ordinal, UnitDisplay.weightText(kg: value, unit: .kg) + " kg"])
          } ?? ordinal
        let text = label + " " + anchor
        return plan.topSetDropKg == nil ? text : withEffort(text)
      }
      return plan.topSetDropKg == nil ? intensity ?? anchor : withEffort(anchor)
    }
    if plan.hasUnspecifiedLoad {
      let key: StudentStrings.Key = plan.isBodyweight ? .bodyweightShort : .loadTypeFreeWeight
      return withEffort(StudentStrings.localized(key))
    }
    return intensity ?? "—"
  }

  var repetitionText: String {
    guard logID != nil, let reps else { return targetText }
    if setType.isFailure { return String(reps) }
    if let target = plan?.reps, target != reps { return "\(reps)/\(targetText)" }
    return String(reps)
  }

  var targetText: String {
    if setType.isFailure {
      return reps.map(String.init) ?? StudentStrings.localized(.loadTypeFailure)
    }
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
  let isAdded: Bool
  let name: String
  let note: String?
  let sets: [CalendarSet]
  var blocks: [Block] { grouped(by: \.loadText) }
  var historyBlocks: [Block] { grouped(by: \.historyLoad) }
  var completedCount: Int { sets.filter { $0.completed && !$0.failed && !$0.assumed }.count }
  var done: Bool { !sets.isEmpty && completedCount == sets.count }

  init(entry: StudentPlanExercise, sets: [CalendarSet]) {
    self.init(id: entry.id, exercise: entry.exercise, note: entry.historyNote(), sets: sets)
  }

  init(
    id: UUID, exercise: Exercise?, note: String? = nil, isAdded: Bool = false, sets: [CalendarSet]
  ) {
    self.id = id
    self.isAdded = isAdded
    name =
      exercise.map { StudentExerciseName.display($0) } ?? StudentStrings.localized(.calendarAction)
    self.note = CoachNoteDisplay.text(note)
    self.sets = sets.filter { !$0.warmup }.sorted { $0.index < $1.index }
  }

  private func grouped(by load: KeyPath<CalendarSet, String>) -> [Block] {
    var result = [Block]()
    var previousReference: UUID?
    for row in self.sets {
      let reference = load == \.historyLoad && row.logID == nil ? row.plan?.refRowKey : nil
      defer { previousReference = reference }
      let weight = row[keyPath: load]
      let reps = row.targetText
      if let last = result.last, last.weight == weight, last.reps == reps,
        previousReference == reference
      {
        result[result.count - 1].count += 1
      } else {
        result.append(Block(reps: reps, weight: weight))
      }
    }
    return result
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
  var recordedWeek: Int?
  var week: Int? { day?.weekNumber ?? recordedWeek }
  var code: String {
    guard let week, let number else { return StudentStrings.localized(.calendarTrained) }
    return "W\(week)D\(number)"
  }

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

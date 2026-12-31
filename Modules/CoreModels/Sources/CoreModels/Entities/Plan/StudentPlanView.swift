import Foundation

/// Student-facing, read-only projection of the current cycle plan.
/// Produced by the coach-side publish mapper; the student side never sees the
/// coach's editing-time draft types (PlanRule / WeeklyVariation).
public struct StudentPlanView: Codable, Hashable, Sendable {
  public var daySkipEnabled: Bool
  public var actualCompletionDateEnabled: Bool
  public var dateWindow: TrainingDateWindow?
  public var handoff: StudentPlanHandoff?
  public let cycleID: UUID
  public let weekIndex: Int
  public let startDate: Date
  /// Coach-authored cycle end before plan-level shifts are applied.
  public let endDate: Date?
  /// `.regular` when absent — pre-033 cached projections carry no kind.
  /// Drives the student dashboard "教练正在为你排第一份正式计划" row
  /// (spec 033 §12): an adaptation-week plan is not the first regular plan.
  public let planKind: PlanKind
  public let publishedAt: Date?
  public let totalShiftDays: Int
  public let latestShiftCreatedAt: Date?
  public let days: [StudentPlanDay]

  public init(
    cycleID: UUID,
    dateWindow: TrainingDateWindow? = nil,
    handoff: StudentPlanHandoff? = nil,
    daySkipEnabled: Bool = false,
    actualCompletionDateEnabled: Bool = false,
    weekIndex: Int,
    startDate: Date,
    endDate: Date? = nil,
    planKind: PlanKind = .regular,
    publishedAt: Date? = nil,
    totalShiftDays: Int = 0,
    latestShiftCreatedAt: Date? = nil,
    days: [StudentPlanDay]
  ) {
    self.daySkipEnabled = daySkipEnabled
    self.actualCompletionDateEnabled = actualCompletionDateEnabled
    self.handoff = handoff
    self.dateWindow = dateWindow
    self.cycleID = cycleID
    self.weekIndex = weekIndex
    self.startDate = startDate
    self.endDate = endDate
    self.planKind = planKind
    self.publishedAt = publishedAt
    self.totalShiftDays = totalShiftDays
    self.latestShiftCreatedAt = latestShiftCreatedAt
    self.days = days
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    daySkipEnabled = try container.decodeIfPresent(Bool.self, forKey: .daySkipEnabled) ?? false
    actualCompletionDateEnabled =
      try container.decodeIfPresent(Bool.self, forKey: .actualCompletionDateEnabled) ?? false
    dateWindow = try container.decodeIfPresent(
      TrainingDateWindow.self, forKey: .dateWindow)
    handoff = try container.decodeIfPresent(StudentPlanHandoff.self, forKey: .handoff)
    cycleID = try container.decode(UUID.self, forKey: .cycleID)
    weekIndex = try container.decode(Int.self, forKey: .weekIndex)
    startDate = try container.decode(Date.self, forKey: .startDate)
    endDate = try container.decodeIfPresent(Date.self, forKey: .endDate)
    planKind = try container.decodeIfPresent(PlanKind.self, forKey: .planKind) ?? .regular
    publishedAt = try container.decodeIfPresent(Date.self, forKey: .publishedAt)
    totalShiftDays = try container.decodeIfPresent(Int.self, forKey: .totalShiftDays) ?? 0
    latestShiftCreatedAt = try container.decodeIfPresent(Date.self, forKey: .latestShiftCreatedAt)
    days = try container.decode([StudentPlanDay].self, forKey: .days)
  }

  private enum CodingKeys: String, CodingKey {
    case dateWindow, handoff, daySkipEnabled, actualCompletionDateEnabled
    case cycleID = "cycleId"
    case weekIndex
    case startDate
    case endDate
    case planKind
    case publishedAt
    case totalShiftDays
    case latestShiftCreatedAt
    case days
  }
}

public struct StudentPlanDay: Codable, Hashable, Sendable, Identifiable {
  public let id: UUID
  public let weekNumber: Int
  public let dayOfWeek: Int
  public let sortOrder: Int
  /// The coach-authored recommended date.
  public let scheduledDate: Date
  /// Present when an athlete move overrides the coach date.
  public let coachDate: Date?
  /// Latest override for the student-facing recommended date.
  /// Sequence progression deliberately does not consume this value (spec 080).
  public let shiftedToDate: Date?
  public let completedAt: Date?
  public let actualCompletionDate: String?
  public let completionSource: String?
  public var skip: DaySkip?
  public var warmup: PreTrainingWarmup?
  public let exercises: [StudentPlanExercise]

  /// Student-facing recommended date, including the latest coach-authored shift (spec 080).
  public var date: Date { shiftedToDate ?? scheduledDate }

  public init(
    id: UUID,
    weekNumber: Int = 1,
    dayOfWeek: Int = 1,
    sortOrder: Int = 0,
    date: Date,
    coachDate: Date? = nil,
    shiftedToDate: Date? = nil,
    completedAt: Date? = nil,
    actualCompletionDate: String? = nil,
    completionSource: String? = nil,
    skip: DaySkip? = nil,
    warmup: PreTrainingWarmup? = nil,
    exercises: [StudentPlanExercise]
  ) {
    self.id = id
    self.weekNumber = weekNumber
    self.dayOfWeek = dayOfWeek
    self.sortOrder = sortOrder
    self.scheduledDate = date
    self.coachDate = coachDate
    self.shiftedToDate = shiftedToDate
    self.completedAt = completedAt
    self.actualCompletionDate = actualCompletionDate
    self.completionSource = completionSource
    self.skip = skip
    self.warmup = warmup
    self.exercises = exercises
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(UUID.self, forKey: .id)
    weekNumber = try container.decodeIfPresent(Int.self, forKey: .weekNumber) ?? 1
    dayOfWeek = try container.decodeIfPresent(Int.self, forKey: .dayOfWeek) ?? 1
    sortOrder = try container.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
    scheduledDate = try container.decode(Date.self, forKey: .scheduledDate)
    coachDate = try container.decodeIfPresent(Date.self, forKey: .coachDate)
    shiftedToDate = try container.decodeIfPresent(Date.self, forKey: .shiftedToDate)
    completedAt = try container.decodeIfPresent(Date.self, forKey: .completedAt)
    actualCompletionDate = try container.decodeIfPresent(String.self, forKey: .actualCompletionDate)
    completionSource = try container.decodeIfPresent(String.self, forKey: .completionSource)
    skip = try? container.decode(DaySkip.self, forKey: .skip)
    warmup = try? container.decode(PreTrainingWarmup.self, forKey: .warmup)
    exercises = try container.decode([StudentPlanExercise].self, forKey: .exercises)
  }

  public func replacingCompletion(
    completedAt: Date?,
    source: String?, actualDate: String? = nil
  ) -> StudentPlanDay {
    StudentPlanDay(
      id: id,
      weekNumber: weekNumber,
      dayOfWeek: dayOfWeek,
      sortOrder: sortOrder,
      date: scheduledDate,
      coachDate: coachDate,
      shiftedToDate: shiftedToDate,
      completedAt: completedAt,
      actualCompletionDate: actualDate,
      completionSource: source,
      skip: completedAt == nil ? skip : nil, warmup: warmup, exercises: exercises
    )
  }

  private enum CodingKeys: String, CodingKey {
    case id, weekNumber, dayOfWeek, sortOrder
    case scheduledDate = "date"
    case coachDate, shiftedToDate
    case completedAt
    case actualCompletionDate, completionSource
    case exercises, warmup, skip
  }
}

/// Sequence-progression derivations shared by every student surface.
public struct StudentPlanSequence: Equatable, Sendable {
  public let orderedDays: [StudentPlanDay]

  public init(days: [StudentPlanDay]) {
    self.orderedDays = days.sorted(by: Self.precedes)
  }

  public var cursorDay: StudentPlanDay? {
    orderedDays.first { $0.completedAt == nil && $0.skip?.status != .approved }
  }

  public func day(after dayID: UUID) -> StudentPlanDay? {
    guard let index = orderedDays.firstIndex(where: { $0.id == dayID }) else { return nil }
    return orderedDays.indices.contains(index + 1) ? orderedDays[index + 1] : nil
  }

  /// Canonical ordering from backend spec 035 §术语与排序正典. Do not add
  /// date-based or UI-local variants: the cursor must be clock-independent.
  public static func orderedDays(in plan: StudentPlanView) -> [StudentPlanDay] {
    plan.days.sorted(by: precedes)
  }

  /// The first incomplete day in canonical sequence order.
  public static func cursorDay(in plan: StudentPlanView) -> StudentPlanDay? {
    orderedDays(in: plan).first { $0.completedAt == nil && $0.skip?.status != .approved }
  }

  public static func day(after dayID: UUID, in plan: StudentPlanView) -> StudentPlanDay? {
    let days = orderedDays(in: plan)
    guard let index = days.firstIndex(where: { $0.id == dayID }) else { return nil }
    return days.indices.contains(index + 1) ? days[index + 1] : nil
  }

  public static func precedes(_ lhs: StudentPlanDay, _ rhs: StudentPlanDay) -> Bool {
    if lhs.weekNumber != rhs.weekNumber { return lhs.weekNumber < rhs.weekNumber }
    if lhs.dayOfWeek != rhs.dayOfWeek { return lhs.dayOfWeek < rhs.dayOfWeek }
    if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
    return lhs.id.uuidString < rhs.id.uuidString
  }
}

/// A single prescribed set the student is asked to perform.
/// `setIndex` is zero-based throughout the execution domain.
/// `reps` is the single target or lower bound; `repsMax` is the optional upper
/// bound of a range. `rpe` is optional (the coach may leave it blank). Weights
/// use Decimal-as-string per the project codec to avoid float drift on 2.5kg
/// increments.
public struct PrescribedSet: Codable, Hashable, Sendable, Identifiable {
  public let id: UUID
  public let setIndex: Int
  /// Wire identity for references. Older snapshots only recorded the log position.
  public let setNumber: Int?
  public let setType: SetType
  public let weightKg: Decimal?
  let usesLegacyBodyweightMarker: Bool
  /// Stored separately when a coach prescribes both a range and an intensity.
  private let independentWeightRange: ClosedRange<Decimal>?
  public var weightRange: ClosedRange<Decimal>? {
    if case .weightRange(let low, let high) = intensity, low <= high { return low...high }
    return independentWeightRange
  }
  public let intensity: PrescribedIntensity?
  public let topSetDropKg: Decimal?
  public let refRowKey: UUID?
  public let refSetNumber: Int?
  public let refActualKg: Decimal?
  public let pctLift: LiftFamily?
  /// Percentage reference. Missing cached values retain the backend contract's
  /// default registered-1RM meaning.
  public let percentageAnchor: PercentageAnchor?
  /// Legacy rows omit the wire mode. New rows retain it even with sparse values.
  public let loadMode: PlanLoadMode?
  public let reps: Int?
  public let repsMax: Int?
  public let restSeconds: Int?
  /// Original student-visible coach cue for this set (spec 043 §G).
  public let coachNote: String?
  public let filledBy: String?

  public init(
    id: UUID,
    setIndex: Int,
    setNumber: Int? = nil,
    setType: SetType = .working,
    weightKg: Decimal? = nil,
    weightRange: ClosedRange<Decimal>? = nil,
    usesLegacyBodyweightMarker: Bool = false,
    intensity: PrescribedIntensity? = nil,
    topSetDropKg: Decimal? = nil,
    refRowKey: UUID? = nil,
    refSetNumber: Int? = nil,
    refActualKg: Decimal? = nil,
    pctLift: LiftFamily? = nil,
    percentageAnchor: PercentageAnchor? = nil,
    loadMode: PlanLoadMode? = nil,
    reps: Int? = nil,
    repsMax: Int? = nil,
    rpe: Decimal? = nil,
    restSeconds: Int? = nil,
    coachNote: String? = nil,
    filledBy: String? = nil
  ) {
    self.id = id
    self.setIndex = setIndex
    self.setNumber = setNumber
    self.setType = setType
    self.weightKg = weightKg
    self.independentWeightRange = weightRange
    self.usesLegacyBodyweightMarker = usesLegacyBodyweightMarker
    self.intensity = intensity ?? rpe.map(PrescribedIntensity.rpe)
    if case .some(.percentage) = self.intensity {
      self.percentageAnchor = percentageAnchor ?? .registeredOneRM
    } else {
      self.percentageAnchor = percentageAnchor
    }
    self.topSetDropKg = topSetDropKg
    self.refRowKey = refRowKey
    self.refSetNumber = refSetNumber
    self.refActualKg = refActualKg
    self.pctLift = pctLift
    self.loadMode = loadMode
    self.reps = reps
    self.repsMax = repsMax
    self.restSeconds = restSeconds
    self.coachNote = coachNote
    self.filledBy = filledBy
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(UUID.self, forKey: .id)
    setNumber = try container.decodeIfPresent(Int.self, forKey: .setNumber)
    setIndex = try container.decode(Int.self, forKey: .setIndex)
    setType = try container.decodeIfPresent(SetType.self, forKey: .setType) ?? .working
    weightKg = try container.decodeDecimalIfPresent(forKey: .weightKg)
    reps = try container.decodeIfPresent(Int.self, forKey: .reps)
    repsMax = try container.decodeIfPresent(Int.self, forKey: .repsMax)
    independentWeightRange = try container.decodeIfPresent(
      ClosedRange<Decimal>.self, forKey: .weightRange)
    let legacyRPE = try container.decodeDecimalIfPresent(forKey: .rpe)
    intensity =
      try container.decodeIfPresent(PrescribedIntensity.self, forKey: .intensity)
      ?? legacyRPE.map(PrescribedIntensity.rpe)
    let decodedPercentageAnchor = try container.decodeIfPresent(
      PercentageAnchor.self,
      forKey: .percentageAnchor
    )
    if case .some(.percentage) = intensity {
      percentageAnchor = decodedPercentageAnchor ?? .registeredOneRM
    } else {
      percentageAnchor = decodedPercentageAnchor
    }
    topSetDropKg = try container.decodeDecimalIfPresent(forKey: .topSetDropKg)
    refRowKey = try container.decodeIfPresent(UUID.self, forKey: .refRowKey)
    refSetNumber = try container.decodeIfPresent(Int.self, forKey: .refSetNumber)
    refActualKg = try container.decodeDecimalIfPresent(forKey: .refActualKg)
    pctLift = try container.decodeIfPresent(String.self, forKey: .pctLift)
      .flatMap(LiftFamily.init(rawValue:))
    loadMode = try container.decodeIfPresent(PlanLoadMode.self, forKey: .loadMode)
    usesLegacyBodyweightMarker =
      try container.decodeIfPresent(Bool.self, forKey: .usesLegacyBodyweightMarker)
      ?? (loadMode == .bodyweight)
    restSeconds = try container.decodeIfPresent(Int.self, forKey: .restSeconds)
    coachNote = try container.decodeIfPresent(String.self, forKey: .coachNote)
    filledBy = try container.decodeIfPresent(String.self, forKey: .filledBy)
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(id, forKey: .id)
    try container.encodeIfPresent(setNumber, forKey: .setNumber)
    try container.encode(setIndex, forKey: .setIndex)
    try container.encode(setType, forKey: .setType)
    try container.encodeDecimalStringIfPresent(weightKg, forKey: .weightKg)
    try container.encodeIfPresent(reps, forKey: .reps)
    try container.encodeIfPresent(repsMax, forKey: .repsMax)
    try container.encodeIfPresent(independentWeightRange, forKey: .weightRange)
    try container.encodeIfPresent(intensity, forKey: .intensity)
    try container.encodeIfPresent(percentageAnchor, forKey: .percentageAnchor)
    try container.encodeDecimalStringIfPresent(topSetDropKg, forKey: .topSetDropKg)
    try container.encodeIfPresent(refRowKey, forKey: .refRowKey)
    try container.encodeIfPresent(refSetNumber, forKey: .refSetNumber)
    try container.encodeDecimalStringIfPresent(refActualKg, forKey: .refActualKg)
    try container.encodeIfPresent(pctLift, forKey: .pctLift)
    try container.encodeIfPresent(loadMode, forKey: .loadMode)
    if loadMode == .bodyweight {
      try container.encode(usesLegacyBodyweightMarker, forKey: .usesLegacyBodyweightMarker)
    }
    try container.encodeDecimalStringIfPresent(rpe, forKey: .rpe)
    try container.encodeIfPresent(restSeconds, forKey: .restSeconds)
    try container.encodeIfPresent(coachNote, forKey: .coachNote)
    try container.encodeIfPresent(filledBy, forKey: .filledBy)
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case setIndex, setNumber, setType
    case weightKg
    case intensity
    case weightRange, usesLegacyBodyweightMarker
    case topSetDropKg, percentageAnchor, loadMode
    case refRowKey, refSetNumber, refActualKg, pctLift
    case reps, repsMax, rpe, restSeconds, coachNote, filledBy
  }

  /// Compatibility accessor for legacy RPE-only consumers. Other intensity
  /// forms deliberately do not masquerade as RPE.
  public var rpe: Decimal? {
    guard case .rpe(let value) = intensity else { return nil }
    return value
  }
}

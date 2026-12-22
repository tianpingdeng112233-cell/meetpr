import CoreModels
import Foundation

public struct PlanDTO: Codable, Equatable, Sendable {
  public let id: UUID
  public let coachID: UUID?
  public let traineeID: UUID
  public let name: String
  public let startDate: Date
  public let endDate: Date
  public let planWeeks: Int
  public let anchorWeekday: Int?
  /// Decodes as `.regular` when absent (pre-033 fixtures).
  public let kind: PlanKind
  public let source: PlanSource
  public let sourceTemplateID: UUID?
  public let status: PlanStatus
  public let totalShiftDays: Int
  public let latestShiftCreatedAt: Date?
  public let publishedAt: Date?
  public let createdAt: Date
  public let updatedAt: Date

  public init(
    id: UUID,
    coachID: UUID?,
    traineeID: UUID,
    name: String,
    startDate: Date,
    endDate: Date,
    planWeeks: Int,
    anchorWeekday: Int? = nil,
    kind: PlanKind = .regular,
    source: PlanSource,
    sourceTemplateID: UUID? = nil,
    status: PlanStatus,
    totalShiftDays: Int = 0,
    latestShiftCreatedAt: Date? = nil,
    publishedAt: Date? = nil,
    createdAt: Date,
    updatedAt: Date
  ) {
    self.id = id
    self.coachID = coachID
    self.traineeID = traineeID
    self.name = name
    self.startDate = startDate
    self.endDate = endDate
    self.planWeeks = planWeeks
    self.anchorWeekday = anchorWeekday
    self.kind = kind
    self.source = source
    self.sourceTemplateID = sourceTemplateID
    self.status = status
    self.totalShiftDays = totalShiftDays
    self.latestShiftCreatedAt = latestShiftCreatedAt
    self.publishedAt = publishedAt
    self.createdAt = createdAt
    self.updatedAt = updatedAt
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(UUID.self, forKey: .id)
    coachID = try container.decodeIfPresent(UUID.self, forKey: .coachID)
    traineeID = try container.decode(UUID.self, forKey: .traineeID)
    name = try container.decode(String.self, forKey: .name)
    startDate = try container.decode(Date.self, forKey: .startDate)
    endDate = try container.decode(Date.self, forKey: .endDate)
    planWeeks = try container.decode(Int.self, forKey: .planWeeks)
    anchorWeekday = try container.decodeIfPresent(Int.self, forKey: .anchorWeekday)
    kind = try container.decodeIfPresent(PlanKind.self, forKey: .kind) ?? .regular
    source = try container.decode(PlanSource.self, forKey: .source)
    sourceTemplateID = try container.decodeIfPresent(UUID.self, forKey: .sourceTemplateID)
    status = try container.decode(PlanStatus.self, forKey: .status)
    totalShiftDays = try container.decodeIfPresent(Int.self, forKey: .totalShiftDays) ?? 0
    latestShiftCreatedAt = try container.decodeIfPresent(Date.self, forKey: .latestShiftCreatedAt)
    publishedAt = try container.decodeIfPresent(Date.self, forKey: .publishedAt)
    createdAt = try container.decode(Date.self, forKey: .createdAt)
    updatedAt = try container.decode(Date.self, forKey: .updatedAt)
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case coachID = "coachId"
    case traineeID = "traineeId"
    case name
    case startDate
    case endDate
    case planWeeks
    case anchorWeekday
    case kind
    case source
    case sourceTemplateID = "sourceTemplateId"
    case status
    case totalShiftDays
    case latestShiftCreatedAt
    case publishedAt
    case createdAt
    case updatedAt
  }
}

public struct PlansResponseDTO: Codable, Equatable, Sendable {
  public let plans: [PlanDTO]

  public init(plans: [PlanDTO]) {
    self.plans = plans
  }
}

public struct PlanWithChildrenDTO: Codable, Equatable, Sendable {
  public let plan: PlanDTO
  public var actualCompletionDateEnabled = false
  public var weekDateOptions: [WeekDateOptions]?
  public let days: [PlanDayDTO]

  public init(plan: PlanDTO, days: [PlanDayDTO]) {
    self.plan = plan
    self.days = days
  }

  public init(from decoder: Decoder) throws {
    plan = try PlanDTO(from: decoder)
    let container = try decoder.container(keyedBy: CodingKeys.self)
    actualCompletionDateEnabled =
      try container.decodeIfPresent(Bool.self, forKey: .actualCompletionDateEnabled) ?? false
    weekDateOptions = try container.decodeIfPresent(
      [WeekDateOptions].self, forKey: .weekDateOptions)
    days = try container.decodeIfPresent([PlanDayDTO].self, forKey: .days) ?? []
  }

  public func encode(to encoder: Encoder) throws {
    try plan.encode(to: encoder)
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(actualCompletionDateEnabled, forKey: .actualCompletionDateEnabled)
    try container.encodeIfPresent(weekDateOptions, forKey: .weekDateOptions)
    try container.encode(days, forKey: .days)
  }

  private enum CodingKeys: String, CodingKey {
    case days, actualCompletionDateEnabled, weekDateOptions
  }
}

public struct PlanDayDTO: Codable, Equatable, Sendable {
  public let id: UUID
  public let planID: UUID
  public let dayOfWeek: Int
  public let weekNumber: Int
  public let sortOrder: Int
  public let coachDate: Date?
  public let shiftedToDate: Date?
  public let completedAt: Date?
  public let actualCompletionDate: String?
  public let completionSource: String?
  public let exercises: [PlanExerciseDTO]

  public init(
    id: UUID,
    planID: UUID,
    dayOfWeek: Int,
    weekNumber: Int,
    sortOrder: Int,
    coachDate: Date? = nil,
    shiftedToDate: Date? = nil,
    completedAt: Date? = nil,
    actualCompletionDate: String? = nil,
    completionSource: String? = nil,
    exercises: [PlanExerciseDTO] = []
  ) {
    self.id = id
    self.planID = planID
    self.dayOfWeek = dayOfWeek
    self.weekNumber = weekNumber
    self.sortOrder = sortOrder
    self.coachDate = coachDate
    self.shiftedToDate = shiftedToDate
    self.completedAt = completedAt
    self.actualCompletionDate = actualCompletionDate
    self.completionSource = completionSource
    self.exercises = exercises
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case planID = "planId"
    case dayOfWeek
    case weekNumber
    case sortOrder
    case coachDate, shiftedToDate
    case completedAt
    case actualCompletionDate, completionSource
    case exercises
  }
}

public struct PlanExerciseDTO: Codable, Equatable, Sendable {
  public let id: UUID
  public let rowKey: UUID?
  public let planDayID: UUID
  public let exerciseID: UUID
  public let isMainLift: Bool
  public let sortOrder: Int
  public let notes: String?
  public let sets: [PlanSetDTO]

  public init(
    id: UUID,
    rowKey: UUID? = nil,
    planDayID: UUID,
    exerciseID: UUID,
    isMainLift: Bool,
    sortOrder: Int,
    notes: String? = nil,
    sets: [PlanSetDTO] = []
  ) {
    self.id = id
    self.rowKey = rowKey
    self.planDayID = planDayID
    self.exerciseID = exerciseID
    self.isMainLift = isMainLift
    self.sortOrder = sortOrder
    self.notes = notes
    self.sets = sets
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case rowKey
    case planDayID = "planDayId"
    case exerciseID = "exerciseId"
    case isMainLift
    case sortOrder
    case notes
    case sets
  }
}

public struct PlanSetDTO: Codable, Equatable, Sendable {
  public let id: UUID
  public let planExerciseID: UUID
  public let setNumber: Int
  public let targetReps: Int
  public let targetRepsMax: Int?
  public let intensityMode: IntensityMode?
  public let targetValue: Decimal?
  public let loadMode: PlanLoadMode?
  public let topSetDropKg: Decimal?
  public let refRowKey: UUID?
  public let refSetNumber: Int?
  public let refActualKg: Decimal?
  public let pctLift: LiftFamily?
  public let targetPct: Decimal?
  public let percentageAnchor: PercentageAnchor?
  public let targetRPE: Decimal?
  public let rirTarget: Int?
  public let rpeLow: Decimal?
  public let rpeHigh: Decimal?
  public let weightLow: Decimal?
  public let weightHigh: Decimal?
  public let targetWeight: Decimal?
  public let setType: SetType
  public let restSeconds: Int?
  /// Student-visible coach cue (spec 043 §G); `nil` from pre-043 backends.
  public let coachNote: String?
  public let createdAt: Date

  public init(
    id: UUID,
    planExerciseID: UUID,
    setNumber: Int,
    targetReps: Int,
    targetRepsMax: Int? = nil,
    intensityMode: IntensityMode?,
    targetValue: Decimal?,
    loadMode: PlanLoadMode? = nil,
    topSetDropKg: Decimal? = nil,
    refRowKey: UUID? = nil,
    refSetNumber: Int? = nil,
    refActualKg: Decimal? = nil,
    pctLift: LiftFamily? = nil,
    targetPct: Decimal? = nil,
    percentageAnchor: PercentageAnchor? = nil,
    targetRPE: Decimal? = nil,
    rirTarget: Int? = nil,
    rpeLow: Decimal? = nil,
    rpeHigh: Decimal? = nil,
    weightLow: Decimal? = nil,
    weightHigh: Decimal? = nil,
    targetWeight: Decimal? = nil,
    setType: SetType,
    restSeconds: Int? = nil,
    coachNote: String? = nil,
    createdAt: Date
  ) {
    self.id = id
    self.planExerciseID = planExerciseID
    self.setNumber = setNumber
    self.targetReps = targetReps
    self.targetRepsMax = targetRepsMax
    self.intensityMode = intensityMode
    self.targetValue = targetValue
    self.loadMode = loadMode
    self.topSetDropKg = topSetDropKg
    self.refRowKey = refRowKey
    self.refSetNumber = refSetNumber
    self.refActualKg = refActualKg
    self.pctLift = pctLift
    self.targetPct = targetPct
    self.percentageAnchor = percentageAnchor
    self.targetRPE = targetRPE
    self.rirTarget = rirTarget
    self.rpeLow = rpeLow
    self.rpeHigh = rpeHigh
    self.weightLow = weightLow
    self.weightHigh = weightHigh
    self.targetWeight = targetWeight
    self.setType = setType
    self.restSeconds = restSeconds
    self.coachNote = coachNote
    self.createdAt = createdAt
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(UUID.self, forKey: .id)
    planExerciseID = try container.decode(UUID.self, forKey: .planExerciseID)
    setNumber = try container.decode(Int.self, forKey: .setNumber)
    targetReps = try container.decode(Int.self, forKey: .targetReps)
    targetRepsMax = try container.decodeIfPresent(Int.self, forKey: .targetRepsMax)
    intensityMode = try container.decodeIfPresent(IntensityMode.self, forKey: .intensityMode)
    targetValue = try container.decodeDecimalIfPresent(forKey: .targetValue)
    loadMode = try container.decodeIfPresent(PlanLoadMode.self, forKey: .loadMode)
    topSetDropKg = try container.decodeDecimalIfPresent(forKey: .topSetDropKg)
    refRowKey = try container.decodeIfPresent(UUID.self, forKey: .refRowKey)
    refSetNumber = try container.decodeIfPresent(Int.self, forKey: .refSetNumber)
    refActualKg = try container.decodeDecimalIfPresent(forKey: .refActualKg)
    pctLift = try container.decodeIfPresent(String.self, forKey: .pctLift)
      .flatMap(LiftFamily.init(rawValue:))
    targetPct = try container.decodeDecimalIfPresent(forKey: .targetPct)
    percentageAnchor = PercentageAnchor(
      wireValue: try container.decodeIfPresent(String.self, forKey: .percentageAnchor)
    )
    targetRPE = try container.decodeDecimalIfPresent(forKey: .targetRPE)
    rirTarget = try container.decodeIfPresent(Int.self, forKey: .rirTarget)
    rpeLow = try container.decodeDecimalIfPresent(forKey: .rpeLow)
    rpeHigh = try container.decodeDecimalIfPresent(forKey: .rpeHigh)
    weightLow = try container.decodeDecimalIfPresent(forKey: .weightLow)
    weightHigh = try container.decodeDecimalIfPresent(forKey: .weightHigh)
    targetWeight = try container.decodeDecimalIfPresent(forKey: .targetWeight)
    setType = try container.decode(SetType.self, forKey: .setType)
    restSeconds = try container.decodeIfPresent(Int.self, forKey: .restSeconds)
    coachNote = try container.decodeIfPresent(String.self, forKey: .coachNote)
    createdAt = try container.decode(Date.self, forKey: .createdAt)
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(id, forKey: .id)
    try container.encode(planExerciseID, forKey: .planExerciseID)
    try container.encode(setNumber, forKey: .setNumber)
    try container.encode(targetReps, forKey: .targetReps)
    try container.encodeIfPresent(targetRepsMax, forKey: .targetRepsMax)
    try container.encodeIfPresent(intensityMode, forKey: .intensityMode)
    try container.encodeDecimalStringIfPresent(targetValue, forKey: .targetValue)
    try container.encodeIfPresent(loadMode, forKey: .loadMode)
    try container.encodeDecimalStringIfPresent(topSetDropKg, forKey: .topSetDropKg)
    try container.encodeIfPresent(refRowKey, forKey: .refRowKey)
    try container.encodeIfPresent(refSetNumber, forKey: .refSetNumber)
    try container.encodeDecimalStringIfPresent(refActualKg, forKey: .refActualKg)
    try container.encodeIfPresent(pctLift, forKey: .pctLift)
    try container.encodeDecimalStringIfPresent(targetPct, forKey: .targetPct)
    try container.encodeIfPresent(percentageAnchor?.rawValue, forKey: .percentageAnchor)
    try container.encodeDecimalStringIfPresent(targetRPE, forKey: .targetRPE)
    try container.encodeIfPresent(rirTarget, forKey: .rirTarget)
    try container.encodeDecimalStringIfPresent(rpeLow, forKey: .rpeLow)
    try container.encodeDecimalStringIfPresent(rpeHigh, forKey: .rpeHigh)
    try container.encodeDecimalStringIfPresent(weightLow, forKey: .weightLow)
    try container.encodeDecimalStringIfPresent(weightHigh, forKey: .weightHigh)
    try container.encodeDecimalStringIfPresent(targetWeight, forKey: .targetWeight)
    try container.encode(setType, forKey: .setType)
    try container.encodeIfPresent(restSeconds, forKey: .restSeconds)
    try container.encodeIfPresent(coachNote, forKey: .coachNote)
    try container.encode(createdAt, forKey: .createdAt)
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case planExerciseID = "planExerciseId"
    case setNumber, targetReps, targetRepsMax
    case intensityMode, targetValue, loadMode, topSetDropKg
    case refRowKey, refSetNumber, refActualKg, pctLift
    case targetPct
    case percentageAnchor = "pctAnchor"
    // `convertFromSnakeCase` normalizes `target_rpe` to `targetRpe`.
    case targetRPE = "targetRpe"
    case rirTarget, rpeLow, rpeHigh
    case weightLow, weightHigh, targetWeight
    case setType
    case restSeconds
    case coachNote
    case createdAt
  }
}

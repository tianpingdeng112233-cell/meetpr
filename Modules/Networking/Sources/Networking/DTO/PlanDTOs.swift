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
  public var daySkipEnabled = false
  public var actualCompletionDateEnabled = false
  public var dateWindow: TrainingDateWindow?
  var warmupContents: [String: WarmupTemplateDTO]?
  public let days: [PlanDayDTO]

  public init(plan: PlanDTO, days: [PlanDayDTO]) {
    self.plan = plan
    self.days = days
  }

  public init(from decoder: Decoder) throws {
    plan = try PlanDTO(from: decoder)
    let container = try decoder.container(keyedBy: CodingKeys.self)
    daySkipEnabled = try container.decodeIfPresent(Bool.self, forKey: .daySkipEnabled) ?? false
    actualCompletionDateEnabled =
      try container.decodeIfPresent(Bool.self, forKey: .actualCompletionDateEnabled) ?? false
    dateWindow = try container.decodeIfPresent(
      TrainingDateWindow.self, forKey: .dateWindow)
    warmupContents = try? container.decode(
      [String: WarmupTemplateDTO].self, forKey: .warmupContents)
    days = try container.decodeIfPresent([PlanDayDTO].self, forKey: .days) ?? []
  }

  public func encode(to encoder: Encoder) throws {
    try plan.encode(to: encoder)
    var container = encoder.container(keyedBy: CodingKeys.self)
    if daySkipEnabled { try container.encode(true, forKey: .daySkipEnabled) }
    try container.encode(actualCompletionDateEnabled, forKey: .actualCompletionDateEnabled)
    try container.encodeIfPresent(dateWindow, forKey: .dateWindow)
    try container.encodeIfPresent(warmupContents, forKey: .warmupContents)
    try container.encode(days, forKey: .days)
  }

  private enum CodingKeys: String, CodingKey {
    case days, daySkipEnabled, actualCompletionDateEnabled, dateWindow, warmupContents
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
  private var skip: DaySkipPayload?
  public var daySkip: DaySkip? { skip?.value }
  var warmup: WarmupReferenceDTO?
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
    case exercises, warmup, skip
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
  public let tempo: ExerciseTempo?
  public let sets: [PlanSetDTO]

  public init(
    id: UUID,
    rowKey: UUID? = nil,
    planDayID: UUID,
    exerciseID: UUID,
    isMainLift: Bool,
    sortOrder: Int,
    notes: String? = nil,
    sets: [PlanSetDTO] = [],
    tempo: ExerciseTempo? = nil
  ) {
    self.id = id
    self.rowKey = rowKey
    self.planDayID = planDayID
    self.exerciseID = exerciseID
    self.isMainLift = isMainLift
    self.sortOrder = sortOrder
    self.notes = notes
    self.sets = sets
    self.tempo = tempo
  }

  public init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    let tempo = try? ExerciseTempo(
      phases: values.decode([ExerciseTempo.Phase].self, forKey: .tempo),
      label: values.decode(String.self, forKey: .tempoLabel),
      text: values.decodeIfPresent(String.self, forKey: .tempoText))
    try self.init(
      id: values.decode(UUID.self, forKey: .id),
      rowKey: values.decodeIfPresent(UUID.self, forKey: .rowKey),
      planDayID: values.decode(UUID.self, forKey: .planDayID),
      exerciseID: values.decode(UUID.self, forKey: .exerciseID),
      isMainLift: values.decode(Bool.self, forKey: .isMainLift),
      sortOrder: values.decode(Int.self, forKey: .sortOrder),
      notes: values.decodeIfPresent(String.self, forKey: .notes),
      sets: values.decode([PlanSetDTO].self, forKey: .sets),
      tempo: tempo)
  }

  public func encode(to encoder: Encoder) throws {
    var values = encoder.container(keyedBy: CodingKeys.self)
    try values.encode(id, forKey: .id)
    try values.encodeIfPresent(rowKey, forKey: .rowKey)
    try values.encode(planDayID, forKey: .planDayID)
    try values.encode(exerciseID, forKey: .exerciseID)
    try values.encode(isMainLift, forKey: .isMainLift)
    try values.encode(sortOrder, forKey: .sortOrder)
    try values.encodeIfPresent(notes, forKey: .notes)
    try values.encode(sets, forKey: .sets)
    try values.encodeIfPresent(tempo?.phases, forKey: .tempo)
    try values.encodeIfPresent(tempo?.label, forKey: .tempoLabel)
    try values.encodeIfPresent(tempo?.text, forKey: .tempoText)
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case rowKey
    case planDayID = "planDayId"
    case exerciseID = "exerciseId"
    case isMainLift
    case sortOrder
    case notes
    case sets, tempo, tempoLabel, tempoText
  }
}

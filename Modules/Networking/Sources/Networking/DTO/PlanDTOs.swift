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

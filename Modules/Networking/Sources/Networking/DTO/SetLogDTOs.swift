import CoreModels
import Foundation

public struct CreateSetLogRequestDTO: Encodable, Equatable, Sendable {
  public let planExerciseID: UUID
  public let setIndex: Int
  public let weightKg: Decimal?
  public let reps: Int
  public let actualRIR: Int?
  public let rpe: Decimal?
  public let completed: Bool
  public let loggedDate: String?
  public let failed: Bool
  public let isWarmup: Bool

  public init(
    planExerciseID: UUID,
    setIndex: Int,
    weightKg: Decimal?,
    reps: Int,
    rpe: Decimal? = nil,
    actualRIR: Int? = nil,
    completed: Bool,
    loggedDate: String? = nil,
    failed: Bool = false,
    isWarmup: Bool = false
  ) {
    self.planExerciseID = planExerciseID
    self.setIndex = setIndex
    self.weightKg = weightKg
    self.reps = reps
    self.rpe = rpe
    self.actualRIR = actualRIR
    self.completed = completed
    self.loggedDate = loggedDate
    self.failed = failed
    self.isWarmup = isWarmup
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(planExerciseID, forKey: .planExerciseID)
    try container.encode(setIndex, forKey: .setIndex)
    if let weightKg {
      try container.encodeDecimalString(weightKg, forKey: .weightKg)
    } else {
      try container.encodeNil(forKey: .weightKg)
    }
    try container.encode(reps, forKey: .reps)
    try container.encodeDecimalStringIfPresent(rpe, forKey: .rpe)
    try container.encode(actualRIR, forKey: .actualRIR)
    try container.encode(completed, forKey: .completed)
    try container.encodeIfPresent(loggedDate, forKey: .loggedDate)
    try container.encode(failed, forKey: .failed)
    try container.encode(isWarmup, forKey: .isWarmup)
  }

  private enum CodingKeys: String, CodingKey {
    case planExerciseID = "planExerciseId"
    case setIndex
    case weightKg
    case reps
    case rpe
    case actualRIR = "actualRir"
    case completed
    case loggedDate
    case failed
    case isWarmup
  }
}

public struct CreateSetLogResponseDTO: Codable, Equatable, Sendable {
  public let id: UUID
  public let loggedAt: Date

  public init(id: UUID, loggedAt: Date) {
    self.id = id
    self.loggedAt = loggedAt
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case loggedAt
  }
}

public struct SetLogsResponseDTO: Codable, Equatable, Sendable {
  public let logs: [SetLogDTO]

  public init(logs: [SetLogDTO]) {
    self.logs = logs
  }
}

public struct SetLogDTO: Codable, Equatable, Sendable {
  public let readyVideoID: UUID?
  public let hasVideoSnapshot: Bool
  public let id: UUID
  public let studentID: UUID
  public let planExerciseID: UUID
  public let planDayID: UUID?
  public let exerciseID: UUID?
  public let setIndex: Int
  public let weightKg: Decimal?
  public let reps: Int
  public let toFailure: Bool?
  public let actualRIR: Int?
  public let rpe: Decimal?
  public let coachRPE: Decimal?
  public let completed: Bool
  public let failed: Bool
  public let isWarmup: Bool
  public let filledBy: String?
  public let assumed: Bool
  public let loggedAt: Date
  /// Server-assigned training day (`YYYY-MM-DD`, the student's gym-day).
  public let planDayNumber: Int?
  public let planWeekNumber: Int?
  public let planSessionID: UUID?
  public let loggedDate: String?

  public init(
    id: UUID,
    studentID: UUID,
    planExerciseID: UUID,
    exerciseID: UUID? = nil,
    planDayID: UUID? = nil,
    setIndex: Int,
    weightKg: Decimal?,
    reps: Int, toFailure: Bool? = nil,
    rpe: Decimal? = nil,
    actualRIR: Int? = nil,
    coachRPE: Decimal? = nil,
    completed: Bool,
    failed: Bool = false,
    isWarmup: Bool = false,
    filledBy: String? = nil,
    assumed: Bool = false,
    loggedAt: Date,
    planDayNumber: Int? = nil,
    planWeekNumber: Int? = nil,
    planSessionID: UUID? = nil,
    loggedDate: String? = nil
  ) {
    self.readyVideoID = nil
    self.hasVideoSnapshot = false
    self.id = id
    self.studentID = studentID
    self.planExerciseID = planExerciseID
    self.exerciseID = exerciseID
    self.planDayID = planDayID
    self.setIndex = setIndex
    self.weightKg = weightKg
    self.reps = reps
    self.toFailure = toFailure
    self.rpe = rpe
    self.actualRIR = actualRIR
    self.coachRPE = coachRPE
    self.completed = completed
    self.failed = failed
    self.isWarmup = isWarmup
    self.filledBy = filledBy
    self.assumed = assumed
    self.loggedAt = loggedAt
    self.planDayNumber = planDayNumber
    self.planWeekNumber = planWeekNumber
    self.planSessionID = planSessionID
    self.loggedDate = loggedDate
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    hasVideoSnapshot = container.contains(.readyVideoID)
    readyVideoID = try container.decodeIfPresent(UUID.self, forKey: .readyVideoID)
    id = try container.decode(UUID.self, forKey: .id)
    studentID = try container.decode(UUID.self, forKey: .studentID)
    planExerciseID = try container.decode(UUID.self, forKey: .planExerciseID)
    planDayID = try container.decodeIfPresent(UUID.self, forKey: .planDayID)
    exerciseID = try container.decodeIfPresent(UUID.self, forKey: .exerciseID)
    setIndex = try container.decode(Int.self, forKey: .setIndex)
    weightKg = try container.decodeDecimalIfPresent(forKey: .weightKg)
    reps = try container.decode(Int.self, forKey: .reps)
    toFailure = try container.decodeIfPresent(Bool.self, forKey: .toFailure)
    rpe = try container.decodeDecimalIfPresent(forKey: .rpe)
    actualRIR = try container.decodeIfPresent(Int.self, forKey: .actualRIR)
    coachRPE = try container.decodeDecimalIfPresent(forKey: .coachRPE)
    completed = try container.decode(Bool.self, forKey: .completed)
    failed = try container.decodeIfPresent(Bool.self, forKey: .failed) ?? false
    isWarmup = try container.decodeIfPresent(Bool.self, forKey: .isWarmup) ?? false
    filledBy = try container.decodeIfPresent(String.self, forKey: .filledBy)
    assumed = try container.decodeIfPresent(Bool.self, forKey: .assumed) ?? false
    loggedAt = try container.decode(Date.self, forKey: .loggedAt)
    planDayNumber = try container.decodeIfPresent(Int.self, forKey: .planDayNumber)
    planWeekNumber = try container.decodeIfPresent(Int.self, forKey: .planWeekNumber)
    planSessionID = try container.decodeIfPresent(UUID.self, forKey: .planSessionID)
    loggedDate = try container.decodeIfPresent(String.self, forKey: .loggedDate)
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    if hasVideoSnapshot { try container.encode(readyVideoID, forKey: .readyVideoID) }
    try container.encode(id, forKey: .id)
    try container.encode(studentID, forKey: .studentID)
    try container.encode(planExerciseID, forKey: .planExerciseID)
    try container.encodeIfPresent(exerciseID, forKey: .exerciseID)
    try container.encodeIfPresent(planDayID, forKey: .planDayID)
    try container.encode(setIndex, forKey: .setIndex)
    if let weightKg {
      try container.encodeDecimalString(weightKg, forKey: .weightKg)
    } else {
      try container.encodeNil(forKey: .weightKg)
    }
    try container.encode(reps, forKey: .reps)
    try container.encodeIfPresent(toFailure, forKey: .toFailure)
    try container.encodeDecimalStringIfPresent(rpe, forKey: .rpe)
    try container.encodeIfPresent(actualRIR, forKey: .actualRIR)
    try container.encodeDecimalStringIfPresent(coachRPE, forKey: .coachRPE)
    try container.encode(completed, forKey: .completed)
    try container.encode(failed, forKey: .failed)
    try container.encode(isWarmup, forKey: .isWarmup)
    try container.encodeIfPresent(filledBy, forKey: .filledBy)
    try container.encode(assumed, forKey: .assumed)
    try container.encode(loggedAt, forKey: .loggedAt)
    try container.encodeIfPresent(planDayNumber, forKey: .planDayNumber)
    try container.encodeIfPresent(planWeekNumber, forKey: .planWeekNumber)
    try container.encodeIfPresent(planSessionID, forKey: .planSessionID)
    try container.encodeIfPresent(loggedDate, forKey: .loggedDate)
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case readyVideoID = "readyVideoId"
    case studentID = "studentId"
    case planExerciseID = "planExerciseId"
    case exerciseID = "exerciseId"
    case planDayID = "planDayId"
    case setIndex
    case weightKg
    case reps
    case toFailure
    case rpe
    case actualRIR = "actualRir"
    case coachRPE = "coachRpe"
    case completed
    case failed
    case isWarmup
    case filledBy, assumed
    case loggedAt
    case planDayNumber
    case planWeekNumber
    case planSessionID = "planSessionId"
    case loggedDate
  }
}

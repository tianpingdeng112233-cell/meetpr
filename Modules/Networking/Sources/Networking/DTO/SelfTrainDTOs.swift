import CoreModels
import Foundation

public enum SelfModeDTO: String, Codable, Sendable {
  case coached
  case independent = "self"
}

public struct SelfDayDTO: Codable, Sendable, Equatable, Identifiable {
  public var id: UUID
  public var name: String
  public var position: Int
  public var exerciseIds: [UUID]
  public init(id: UUID, name: String, position: Int, exerciseIds: [UUID]) {
    self.id = id
    self.name = name
    self.position = position
    self.exerciseIds = exerciseIds
  }

}

public struct SelfPRDTO: Codable, Sendable, Equatable, Identifiable {
  public var id: UUID
  public var lift: LiftFamily
  public var entryDate: String
  public var weightKg: Double
  public var recordedAt: Date
  public init(id: UUID, lift: LiftFamily, entryDate: String, weightKg: Double, recordedAt: Date) {
    self.id = id
    self.lift = lift
    self.entryDate = entryDate
    self.weightKg = weightKg
    self.recordedAt = recordedAt
  }

}

public struct SelfProfileDTO: Codable, Sendable, Equatable {
  public var trainingMode: SelfModeDTO
  public var needsChoice: Bool
  public var days: [SelfDayDTO]
  public var prEntries: [SelfPRDTO]
  public var exercises: [Exercise]
  public init(
    trainingMode: SelfModeDTO, needsChoice: Bool, days: [SelfDayDTO], prEntries: [SelfPRDTO],
    exercises: [Exercise]
  ) {
    self.trainingMode = trainingMode
    self.needsChoice = needsChoice
    self.days = days
    self.prEntries = prEntries
    self.exercises = exercises
  }

}

public struct SelfReflectionDTO: Codable, Sendable, Equatable {
  public var goal: String?
  public var achieved: String?
  public var improve: String?
  public init(goal: String?, achieved: String?, improve: String?) {
    self.goal = goal
    self.achieved = achieved
    self.improve = improve
  }
  public func encode(to encoder: Encoder) throws {
    var values = encoder.container(keyedBy: CodingKeys.self)
    try values.encode(goal, forKey: .goal)
    try values.encode(achieved, forKey: .achieved)
    try values.encode(improve, forKey: .improve)
  }
}

public struct SelfSetDTO: Codable, Sendable, Equatable {
  public var isWarmup: Bool
  public var weightKg: Double?
  public var reps: Int
  public var rpe: Double?
  public var failed: Bool
  public var completedAt: Date
  public init(
    isWarmup: Bool, weightKg: Double?, reps: Int, rpe: Double?, failed: Bool, completedAt: Date
  ) {
    self.isWarmup = isWarmup
    self.weightKg = weightKg
    self.reps = reps
    self.rpe = rpe
    self.failed = failed
    self.completedAt = completedAt
  }
  public func encode(to encoder: Encoder) throws {
    var values = encoder.container(keyedBy: CodingKeys.self)
    try values.encode(isWarmup, forKey: .isWarmup)
    try values.encode(weightKg, forKey: .weightKg)
    try values.encode(reps, forKey: .reps)
    try values.encode(rpe, forKey: .rpe)
    try values.encode(failed, forKey: .failed)
    try values.encode(
      completedAt.ISO8601Format(.iso8601WithFractionalSeconds), forKey: .completedAt)
  }
}

public struct SelfExerciseDTO: Codable, Sendable, Equatable {
  public var exerciseId: UUID
  public var note: String?
  public var sets: [SelfSetDTO]
  public init(exerciseId: UUID, note: String?, sets: [SelfSetDTO]) {
    self.exerciseId = exerciseId
    self.note = note
    self.sets = sets
  }
  public func encode(to encoder: Encoder) throws {
    var values = encoder.container(keyedBy: CodingKeys.self)
    try values.encode(exerciseId, forKey: .exerciseId)
    try values.encode(note, forKey: .note)
    try values.encode(sets, forKey: .sets)
  }
}

public struct SelfWorkoutDTO: Codable, Sendable, Equatable {
  public var revision: Int
  public var workoutDate: String
  public var name: String?
  public var startedAt: Date
  public var finishedAt: Date?
  public var endedAt: Date?
  public var pausedSeconds: Int
  public var backfilled: Bool
  public var reflection: SelfReflectionDTO?
  public var exercises: [SelfExerciseDTO]
  public init(
    revision: Int, workoutDate: String, name: String?, startedAt: Date, finishedAt: Date?,
    endedAt: Date?, pausedSeconds: Int, backfilled: Bool, reflection: SelfReflectionDTO?,
    exercises: [SelfExerciseDTO]
  ) {
    self.revision = revision
    self.workoutDate = workoutDate
    self.name = name
    self.startedAt = startedAt
    self.finishedAt = finishedAt
    self.endedAt = endedAt
    self.pausedSeconds = pausedSeconds
    self.backfilled = backfilled
    self.reflection = reflection
    self.exercises = exercises
  }
  public func encode(to encoder: Encoder) throws {
    var values = encoder.container(keyedBy: CodingKeys.self)
    try values.encode(revision, forKey: .revision)
    try values.encode(workoutDate, forKey: .workoutDate)
    try values.encode(name, forKey: .name)
    try values.encode(startedAt.ISO8601Format(.iso8601WithFractionalSeconds), forKey: .startedAt)
    try values.encode(finishedAt?.ISO8601Format(.iso8601WithFractionalSeconds), forKey: .finishedAt)
    try values.encode(endedAt?.ISO8601Format(.iso8601WithFractionalSeconds), forKey: .endedAt)
    try values.encode(pausedSeconds, forKey: .pausedSeconds)
    try values.encode(backfilled, forKey: .backfilled)
    try values.encode(reflection, forKey: .reflection)
    try values.encode(exercises, forKey: .exercises)
  }
}

public struct SelfPageDTO: Decodable, Sendable {
  public var workouts: [SelfChangeDTO]
  public var next: Int
  public var hasMore: Bool
  public init(workouts: [SelfChangeDTO], next: Int, hasMore: Bool) {
    self.workouts = workouts
    self.next = next
    self.hasMore = hasMore
  }

}

public struct SelfConflictDTO: Decodable, Sendable {
  public var current: SelfChangeDTO
  public init(current: SelfChangeDTO) {
    self.current = current
  }

}

extension Date.ISO8601FormatStyle {
  fileprivate static var iso8601WithFractionalSeconds: Self {
    Self(includingFractionalSeconds: true)
  }
}

/// The feed flattens live workouts and tombstones into a single array.
public struct SelfChangeDTO: Decodable, Sendable {
  public let id: UUID
  public let revision: Int
  public let deleted: Bool
  public let syncSeq: Int?
  public let workout: SelfWorkoutDTO?
  private enum Keys: String, CodingKey { case id, revision, deleted, syncSeq }
  public init(from decoder: Decoder) throws {
    let fields = try decoder.container(keyedBy: Keys.self)
    id = try fields.decode(UUID.self, forKey: .id)
    revision = try fields.decode(Int.self, forKey: .revision)
    deleted = try fields.decodeIfPresent(Bool.self, forKey: .deleted) == true
    syncSeq = try fields.decodeIfPresent(Int.self, forKey: .syncSeq)
    workout = deleted ? nil : try SelfWorkoutDTO(from: decoder)
  }
}

/// scope=all includes detached and ad-hoc rows with no plan exercise ID.
public struct SelfHistoryDTO: Decodable, Sendable {
  public struct Row: Decodable, Sendable {
    public let id: UUID
    public let exerciseId: UUID
    public let loggedDate: String
    public let loggedAt: Date
    public let completed: Bool
    public let failed: Bool
    public let assumed: Bool
    public let filledBy: String?
    public let isWarmup: Bool
    public let reps: Int
    public let weightKg: String?
    public let rpe: String?
  }
  public let logs: [Row]
}

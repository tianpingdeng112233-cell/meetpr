import CoreModels
import Foundation

enum QuickLogOutcome: Equatable, Sendable {
  case completed
  case noIncludedSets
  case partialFailure(writtenCount: Int, failedIndex: Int)
  case completionFailed
}

// Top-level homes for TodayWorkoutViewModel's value types (typealiased back
// onto the VM) — keeps the @Observable class body inside SwiftLint's
// type_body_length budget.

public struct TodayWorkoutSetRowDraft: Codable, Equatable, Sendable, Identifiable {
  public let id: UUID
  public let planExerciseID: UUID
  public let rowKey: UUID?
  /// Catalog exercise identity (variation-level) — spec 028 keys e1RM
  /// history and PR detection per exercise+variation, not per plan slot.
  public let exerciseID: UUID
  public let exerciseName: String
  public let exerciseNameEn: String?
  public let isCatalogExercise: Bool
  public let isAccessory: Bool
  /// Coach-assigned plan role (`ExerciseType.mainLift`) — gates the e1RM-based
  /// weight suggestion; variations and accessories fill last logged weight
  /// instead.
  public let isMainLift: Bool
  /// Competition-family resolution from the canonical spec 050 resolver.
  public let liftFamily: LiftFamily?
  /// Used for top-set fallback to earlier exercises.
  public let planExerciseSortOrder: Int
  public var prescribed: PrescribedSet
  /// Optional local-only metadata; old cached drafts decode without these keys.
  public var previousAccessoryWeight: Decimal?
  var allDayOriginalWeight: Decimal?
  var allDayComparisonWeight: Decimal? { prescribed.weightKg ?? allDayOriginalWeight }
  public var isHistoryWeightPrefill: Bool?
  public var actualWeight: Decimal?
  public var actualReps: Int?
  public var actualRIR: Int?
  public var actualRPE: Decimal?
  /// Incomplete media logs retain the editor's legacy default. Keep its origin
  /// locally so reopening the camera does not burn it into the recording.
  var isRPEPlaceholder: Bool?
  var videoBadgeRPE: Decimal? {
    guard actualRIR == nil, completed || failed || isRPEPlaceholder != true else { return nil }
    return actualRPE
  }
  public var completed: Bool
  public var failed: Bool
  public var filledBy: String?
  public var assumed: Bool
  public var loggedSetID: UUID?
  public var recordedAt: Date?
  var loggedDate: String?
  // Optional storage keeps pre-112 queue files decodable.
  private var warmup: Bool?
  public var isWarmup: Bool {
    get { warmup ?? false }
    set { warmup = newValue }
  }
  public var isExtra = false
  public var studentAddedDayID: UUID?
  public var isStudentAdded: Bool { studentAddedDayID != nil }
  var hasSavedRecord: Bool { loggedSetID != nil || recordedAt != nil }
  var isBlankAddedRow: Bool {
    (isExtra || isStudentAdded) && !hasSavedRecord
      && (actualWeight == nil || (prescribed.isFailure && actualWeight == allDayOriginalWeight))
      && actualReps == nil && actualRPE == nil && actualRIR == nil
  }

  var isBlankFailureExtra: Bool { prescribed.isFailure && isBlankAddedRow }

  var incompleteWarmup: Bool {
    isWarmup && (actualWeight == nil || (actualReps ?? 0) <= 0)
  }

  public init(
    id: UUID,
    planExerciseID: UUID,
    rowKey: UUID? = nil,
    exerciseID: UUID,
    exerciseName: String,
    exerciseNameEn: String? = nil,
    isCatalogExercise: Bool = false,
    isAccessory: Bool,
    isMainLift: Bool = false,
    liftFamily: LiftFamily? = nil,
    planExerciseSortOrder: Int = 0,
    prescribed: PrescribedSet,
    actualWeight: Decimal? = nil,
    actualReps: Int? = nil,
    actualRPE: Decimal? = nil,
    actualRIR: Int? = nil,
    completed: Bool = false,
    failed: Bool = false,
    filledBy: String? = nil,
    assumed: Bool = false,
    loggedSetID: UUID? = nil,
    recordedAt: Date? = nil, loggedDate: String? = nil
  ) {
    self.id = id
    self.planExerciseID = planExerciseID
    self.rowKey = rowKey
    self.exerciseID = exerciseID
    self.exerciseName = exerciseName
    self.exerciseNameEn = exerciseNameEn
    self.isCatalogExercise = isCatalogExercise
    self.isAccessory = isAccessory
    self.isMainLift = isMainLift
    self.liftFamily = liftFamily
    self.planExerciseSortOrder = planExerciseSortOrder
    self.prescribed = prescribed
    self.actualWeight = actualWeight
    self.actualReps = actualReps
    self.actualRPE = actualRPE
    self.actualRIR = actualRIR
    self.completed = completed
    self.failed = failed
    self.filledBy = filledBy
    self.assumed = assumed
    self.loggedSetID = loggedSetID
    self.recordedAt = recordedAt
    self.loggedDate = loggedDate
  }

  public var allowsPlateLoadingGuidance: Bool {
    !isAccessory && !prescribed.hasUnspecifiedLoad
  }

  var missingFreeWeightMessage: String? {
    guard prescribed.loadMode == .freeWeight,
      actualWeight.map({ !$0.isNaN && $0 >= 0 }) != true
    else { return nil }
    return StudentStrings.replacing(
      .loadTypeMissingWeight, values: [String(prescribed.setIndex + 1)])
  }

  public var displayExerciseName: String { displayExerciseName(locale: .current) }

  public func displayExerciseName(locale: Locale) -> String {
    guard locale.language.languageCode?.identifier == "en",
      let exerciseNameEn = exerciseNameEn?.trimmingCharacters(in: .whitespacesAndNewlines),
      !exerciseNameEn.isEmpty
    else {
      return CatalogExerciseName.display(exerciseName, isCatalog: isCatalogExercise, locale: locale)
    }
    return exerciseNameEn
  }

  /// Merges a persisted recordSet result into the draft. `assumed` must come along:
  /// a real save overwrites an assumed record server-side, and without the write-back
  /// the ask-coach entry stays hidden until a full reload (sharing eligibility keys on it).
  public mutating func applyPersistResult(
    _ persisted: StudentSetLog,
    completed: Bool,
    failed: Bool
  ) {
    self.completed = completed
    self.failed = failed
    loggedSetID = persisted.id
    recordedAt = persisted.loggedAt
    loggedDate = persisted.loggedDate ?? loggedDate
    filledBy = persisted.filledBy
    assumed = persisted.assumed
  }
}

public struct TodayWorkoutRestTimerState: Equatable, Sendable {
  /// Wall-clock end; remaining time stays correct across background trips.
  public let endsAt: Date
  /// Progress-bar denominator.
  public let totalSeconds: Int
}

public struct ExerciseReference: Equatable, Sendable {
  public let last: ExerciseReferenceSet?
  public let best: ExerciseReferenceSet?

  public init(last: ExerciseReferenceSet?, best: ExerciseReferenceSet?) {
    self.last = last
    self.best = best
  }

  public var hasValue: Bool {
    last != nil || best != nil
  }
}

struct SetWeightSuggestion: Equatable, Sendable {
  enum Basis: Equatable, Sendable {
    case topSetDrop
    case previousSet
    case e1RM(Double)
    /// Most recent logged weight for this exercise from an earlier session
    /// (variation / accessory path).
    case lastLogged
    case percentage(PctAnchorResolutionSource)
  }

  let weightKg: Decimal
  let basis: Basis

  var percentageAnnotation: String? {
    guard case .percentage(let source) = basis, let anchorKg = source.anchorKg else {
      return nil
    }
    let anchor = StudentFormatting.decimal(anchorKg)
    switch source {
    case .registeredOneRM, .fallbackToRegisteredOneRM:
      return StudentStrings.replacing(.todayWorkoutTypes011, values: [anchor])
    case .e1RM:
      return StudentStrings.replacing(.todayWorkoutTypes012, values: [anchor])
    case .topSet:
      return StudentStrings.replacing(.todayWorkoutTypes013, values: [anchor])
    case .unresolved:
      return nil
    }
  }
}

enum SetWeightSuggestionUnavailableReason: Equatable, Sendable {
  case noEligibleE1RMHistory
  case missingPrescribedRPE
  case missingPrescribedReps
  case prescribedRepsOutsideSupportedRange
  case prescribedRPEBelowSupportedRange
  case prescribedRPEAboveSupportedRange
  case noExerciseHistory
  case unsupportedPercentageExercise
  case missingRegisteredOneRM
  case topSetNotCompleted

  var message: String {
    switch self {
    case .noEligibleE1RMHistory:
      StudentStrings.localized(.todayWorkoutTypes001)
    case .missingPrescribedRPE:
      StudentStrings.localized(.todayWorkoutTypes002)
    case .missingPrescribedReps:
      StudentStrings.localized(.todayWorkoutTypes003)
    case .prescribedRepsOutsideSupportedRange:
      StudentStrings.localized(.todayWorkoutTypes004)
    case .prescribedRPEBelowSupportedRange:
      StudentStrings.localized(.todayWorkoutTypes005)
    case .prescribedRPEAboveSupportedRange:
      StudentStrings.localized(.todayWorkoutTypes006)
    case .noExerciseHistory:
      StudentStrings.localized(.todayWorkoutTypes007)
    case .unsupportedPercentageExercise:
      StudentStrings.localized(.todayWorkoutTypes008)
    case .missingRegisteredOneRM:
      StudentStrings.localized(.todayWorkoutTypes009)
    case .topSetNotCompleted:
      StudentStrings.localized(.todayWorkoutTypes010)
    }
  }

  var isPercentageResolutionReason: Bool {
    switch self {
    case .unsupportedPercentageExercise, .missingRegisteredOneRM, .topSetNotCompleted:
      true
    default:
      false
    }
  }
}

struct SetWeightSuggestionOutcome: Equatable, Sendable {
  let suggestion: SetWeightSuggestion?
  let unavailableReason: SetWeightSuggestionUnavailableReason?

  static let unavailableWithoutReason = SetWeightSuggestionOutcome(
    suggestion: nil,
    unavailableReason: nil
  )

  var percentageSource: PctAnchorResolutionSource? {
    guard case .percentage(let source) = suggestion?.basis else { return nil }
    return source
  }
}

public struct ExerciseReferenceSet: Equatable, Sendable {
  public let reps: Int
  public let weightKg: Double
  public let e1RMKg: Double?

  public init(reps: Int, weightKg: Double, e1RMKg: Double? = nil) {
    self.reps = reps
    self.weightKg = weightKg
    self.e1RMKg = e1RMKg
  }

  init(point: E1RMHistoryPoint) {
    self.reps = point.sourceReps
    self.weightKg = point.sourceWeightKg
    self.e1RMKg = point.e1RMKg
  }
}

public struct TodayWorkoutPlanContext: Equatable, Sendable {
  public let planKind: PlanKind
  public let weekIndex: Int
  public let startDate: Date

  public init(planKind: PlanKind, weekIndex: Int, startDate: Date) {
    self.planKind = planKind
    self.weekIndex = weekIndex
    self.startDate = startDate
  }
}

func lastAndBest(
  from points: [E1RMHistoryPoint]
) -> (last: E1RMHistoryPoint?, best: E1RMHistoryPoint?) {
  let last = points.max { $0.computedAt < $1.computedAt }
  let best = points.max { $0.e1RMKg < $1.e1RMKg }
  return (last, best)
}

extension TodayWorkoutSetRowDraft {
  var pendingVideoSlot: VideoAttachment.SetSlot? {
    guard isExtra else { return nil }
    return VideoAttachment.SetSlot(planExerciseID: planExerciseID, setIndex: prescribed.setIndex)
  }
}

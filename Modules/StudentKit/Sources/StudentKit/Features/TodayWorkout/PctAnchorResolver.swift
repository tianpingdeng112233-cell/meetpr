import CoreModels
import Foundation

enum PctAnchorUnresolvedReason: Equatable, Sendable {
  case unsupportedExercise
  case missingRegisteredOneRM
  case topSetNotCompleted
}

enum PctAnchorResolutionSource: Equatable, Sendable {
  case registeredOneRM(anchorKg: Decimal)
  case e1RM(anchorKg: Decimal)
  case topSet(anchorKg: Decimal)
  case fallbackToRegisteredOneRM(anchorKg: Decimal)
  case unresolved(PctAnchorUnresolvedReason)

  var anchorKg: Decimal? {
    switch self {
    case .registeredOneRM(let anchorKg), .e1RM(let anchorKg),
      .topSet(let anchorKg), .fallbackToRegisteredOneRM(let anchorKg):
      anchorKg
    case .unresolved:
      nil
    }
  }
}

struct PctAnchorResolution: Equatable, Sendable {
  let resolvedKg: Decimal?
  let source: PctAnchorResolutionSource
}

enum PctAnchorResolver {
  struct LoggedSet: Equatable, Sendable {
    let exerciseID: UUID
    let planExerciseSortOrder: Int
    let actualWeightKg: Decimal?
    let actualReps: Int?
    let completed: Bool
    let failed: Bool
    var planExerciseID: UUID?
    var setIndex: Int?
    var referencesTopSet = false
    var draftID: UUID?
    var rowKey: UUID?
    var setNumber: Int?
    var systemFilled = false
  }

  struct Input: Equatable, Sendable {
    let percentage: Decimal
    let anchor: PercentageAnchor
    let exerciseFamily: LiftFamily?
    let registeredOneRMKg: Decimal?
    let currentE1RMKg: Double?
    let exerciseID: UUID
    let planExerciseSortOrder: Int
    let sameDaySets: [LoggedSet]
    var planExerciseID: UUID?
    var setIndex: Int?
    var topSetDropKg: Decimal?
    var refRowKey: UUID?
    var refSetNumber: Int?
    var refActualKg: Decimal?
  }

  static func input(
    for target: TodayWorkoutSetRowDraft, in drafts: [TodayWorkoutSetRowDraft],
    percentage: Decimal = 100, currentE1RMKg: Double? = nil, registeredOneRMKg: Decimal? = nil
  ) -> Input {
    let set = target.prescribed
    let sameDaySets = drafts.filter {
      !$0.isWarmup && !$0.isExtra && !$0.isStudentAdded
        && (set.refRowKey != nil || $0.prescribed.setType != .warmup)
    }.map {
      LoggedSet(
        exerciseID: $0.exerciseID,
        planExerciseSortOrder: $0.planExerciseSortOrder,
        actualWeightKg: $0.actualWeight,
        actualReps: $0.actualReps,
        completed: $0.completed,
        failed: $0.failed, planExerciseID: $0.planExerciseID, setIndex: $0.prescribed.setIndex,
        referencesTopSet: $0.prescribed.referencesTopSet, draftID: $0.id,
        rowKey: $0.rowKey, setNumber: $0.prescribed.setNumber ?? $0.prescribed.setIndex + 1,
        systemFilled: $0.assumed || $0.filledBy != nil
      )
    }
    return Input(
      percentage: percentage,
      anchor: target.prescribed.topSetDropKg == nil
        ? target.prescribed.effectivePercentageAnchor : .topSet,
      exerciseFamily: target.percentageFamily,
      registeredOneRMKg: registeredOneRMKg,
      currentE1RMKg: currentE1RMKg,
      exerciseID: target.exerciseID,
      planExerciseSortOrder: target.planExerciseSortOrder,
      sameDaySets: sameDaySets, planExerciseID: target.planExerciseID,
      setIndex: set.setIndex, topSetDropKg: set.topSetDropKg,
      refRowKey: set.refRowKey, refSetNumber: set.refSetNumber, refActualKg: set.refActualKg
    )
  }

  static func resolve(_ input: Input) -> PctAnchorResolution {
    guard input.exerciseFamily != nil || input.anchor == .topSet else {
      return unresolved(.unsupportedExercise)
    }

    switch input.anchor {
    case .registeredOneRM:
      guard let registered = positive(input.registeredOneRMKg) else {
        return unresolved(.missingRegisteredOneRM)
      }
      return resolved(
        percentage: input.percentage,
        anchorKg: registered,
        source: .registeredOneRM(anchorKg: registered)
      )

    case .e1RM:
      if let current = input.currentE1RMKg, current > 0 {
        let anchor = NSDecimalNumber(value: current).decimalValue
        return resolved(
          percentage: input.percentage,
          anchorKg: anchor,
          source: .e1RM(anchorKg: anchor)
        )
      }
      guard let registered = positive(input.registeredOneRMKg) else {
        return unresolved(.missingRegisteredOneRM)
      }
      return resolved(
        percentage: input.percentage,
        anchorKg: registered,
        source: .fallbackToRegisteredOneRM(anchorKg: registered)
      )

    case .topSet:
      guard let anchor = topSetWeight(input) else { return unresolved(.topSetNotCompleted) }
      if let drop = input.topSetDropKg {
        guard anchor > drop else { return unresolved(.topSetNotCompleted) }
        return PctAnchorResolution(resolvedKg: anchor - drop, source: .topSet(anchorKg: anchor))
      }
      return resolved(
        percentage: input.percentage,
        anchorKg: anchor,
        source: .topSet(anchorKg: anchor)
      )
    }
  }

  static func topSetCandidates(_ input: Input) -> [LoggedSet] {
    if let key = input.refRowKey {
      guard let number = input.refSetNumber else { return [] }
      return input.sameDaySets.filter { $0.rowKey == key && $0.setNumber == number }
    }
    // Select the prescription domain before checking completion. An unfinished
    // local top set must never borrow a weight from a previous exercise.
    let local = input.sameDaySets.filter { row in
      guard let slot = input.planExerciseID, row.planExerciseID == slot,
        let index = row.setIndex, let target = input.setIndex
      else { return false }
      return index < target && !row.referencesTopSet
    }
    return local.isEmpty
      ? input.sameDaySets.filter {
        $0.exerciseID == input.exerciseID && $0.planExerciseSortOrder < input.planExerciseSortOrder
      } : local
  }

  private static func topSetWeight(_ input: Input) -> Decimal? {
    let candidates = topSetCandidates(input)
    if let key = input.refRowKey {
      guard input.refSetNumber != nil else { return nil }
      // A missing or unfinished local set must never borrow a stale server value.
      if input.sameDaySets.contains(where: { $0.rowKey == key }) {
        return candidates.first.flatMap(actualWeight)
      }
      return positive(input.refActualKg)
    }
    return candidates.filter { !$0.systemFilled }.compactMap(actualWeight).max()
  }

  private static func actualWeight(_ row: LoggedSet) -> Decimal? {
    guard row.completed, !row.failed, (row.actualReps ?? 0) >= 1 else { return nil }
    return positive(row.actualWeightKg)
  }

  private static func resolved(
    percentage: Decimal,
    anchorKg: Decimal,
    source: PctAnchorResolutionSource
  ) -> PctAnchorResolution {
    let rawWeight =
      NSDecimalNumber(decimal: anchorKg).doubleValue
      * NSDecimalNumber(decimal: percentage).doubleValue / 100
    return PctAnchorResolution(
      resolvedKg: SetWeightSuggestionRounding.roundedDownToPlateStep(rawWeight),
      source: source
    )
  }

  private static func unresolved(
    _ reason: PctAnchorUnresolvedReason
  ) -> PctAnchorResolution {
    PctAnchorResolution(resolvedKg: nil, source: .unresolved(reason))
  }

  private static func positive(_ value: Decimal?) -> Decimal? {
    guard let value, value > 0 else { return nil }
    return value
  }
}

enum SetWeightSuggestionRounding {
  static func roundedDownToPlateStep(_ weight: Double) -> Decimal? {
    // Reversed e1RM and percentage products can land a hair under an exact
    // multiple through binary floating point. Preserve the established nudge.
    let steps = (weight / 2.5 + 1e-6).rounded(.down)
    let rounded = steps * 2.5
    guard rounded > 0 else { return nil }
    return Decimal(rounded)
  }
}

extension TodayWorkoutSetRowDraft {
  var percentageFamily: LiftFamily? { prescribed.pctLift ?? liftFamily }
}

extension PrescribedSet {
  var referencesTopSet: Bool { topSetDropKg != nil || percentageAnchor == .topSet }

  var hasExplicitAnchor: Bool { refRowKey != nil || pctLift != nil }
  var tracksAutomaticWeight: Bool { topSetDropKg != nil || hasExplicitAnchor }

  var usesAnchorWeight: Bool {
    if case .percentage = intensity { return allowsWeightSuggestion }
    return topSetDropKg != nil && allowsWeightSuggestion
  }
}

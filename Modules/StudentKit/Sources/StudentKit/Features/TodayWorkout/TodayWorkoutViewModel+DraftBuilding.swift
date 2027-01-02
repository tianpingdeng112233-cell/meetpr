import CoreModels
import Foundation

// MARK: - Draft building (pure): plan day + existing logs → set-row drafts.
// Split from TodayWorkoutViewModel.swift to keep that file inside the lint
// file_length budget (see specs/055 NOTES.md).
extension TodayWorkoutViewModel {
  func suggestionE1RM(for row: SetRowDraft) -> Double? {
    if let lift = row.prescribed.pctLift { return suggestionE1RMByLift[lift] }
    return suggestionE1RMByExercise[row.exerciseID]
  }

  func weightSuggestion(forSetID setID: UUID) -> SetWeightSuggestion? {
    weightSuggestionOutcome(forSetID: setID).suggestion
  }
  func weightSuggestionOutcome(forSetID setID: UUID) -> SetWeightSuggestionOutcome {
    guard let drafts = currentDrafts,
      let draft = drafts.first(where: { $0.id == setID })
    else {
      return .unavailableWithoutReason
    }
    return Self.weightSuggestionOutcome(
      forSetID: setID,
      in: drafts,
      currentE1RMKg: suggestionE1RM(for: draft),
      lastLoggedWeightKg: lastWeightByExercise[draft.exerciseID],
      registeredOneRMKg: registeredOneRMKg(for: draft.percentageFamily)
    )
  }
  nonisolated static func weightSuggestion(
    forSetID setID: UUID,
    in drafts: [SetRowDraft],
    currentE1RMKg: Double?,
    lastLoggedWeightKg: Decimal? = nil,
    registeredOneRMKg: Decimal? = nil
  ) -> SetWeightSuggestion? {
    weightSuggestionOutcome(
      forSetID: setID,
      in: drafts,
      currentE1RMKg: currentE1RMKg,
      lastLoggedWeightKg: lastLoggedWeightKg,
      registeredOneRMKg: registeredOneRMKg
    ).suggestion
  }
  nonisolated static func weightSuggestionOutcome(
    forSetID setID: UUID,
    in drafts: [SetRowDraft],
    currentE1RMKg: Double?,
    lastLoggedWeightKg: Decimal? = nil,
    registeredOneRMKg: Decimal? = nil
  ) -> SetWeightSuggestionOutcome {
    let drafts = drafts.filter { !$0.isWarmup }
    guard let targetIndex = drafts.firstIndex(where: { $0.id == setID }) else {
      return .unavailableWithoutReason
    }
    let target = drafts[targetIndex]
    guard !target.isExtra, !target.isStudentAdded, target.prescribed.allowsWeightSuggestion,
      !target.prescribed.isFailure || target.prescribed.usesAnchorWeight
        || target.prescribed.usesPercentageIntensity
    else {
      return .unavailableWithoutReason
    }
    // Sparse references have no multiplier. Never substitute history or fill a recorded result.
    if target.prescribed.hasExplicitAnchor,
      !target.prescribed.usesAnchorWeight || target.completed || target.failed
    {
      return .unavailableWithoutReason
    }
    if target.prescribed.topSetDropKg != nil {
      guard !target.completed, !target.failed else { return .unavailableWithoutReason }
      return anchorSuggestionOutcome(
        percentage: 100, target: target, drafts: drafts, currentE1RMKg: nil,
        registeredOneRMKg: nil)
    }
    switch target.prescribed.intensity {
    case .percentage(let percentage):
      return anchorSuggestionOutcome(
        percentage: percentage,
        target: target,
        drafts: drafts,
        currentE1RMKg: currentE1RMKg,
        registeredOneRMKg: registeredOneRMKg
      )
    case .rir, .rpeRange, .weightRange:
      return .unavailableWithoutReason
    case .rpe, nil:
      break
    }
    let baseOutcome: SetWeightSuggestionOutcome
    if target.isMainLift {
      baseOutcome = mainLiftSuggestionOutcome(
        target: target,
        priorDrafts: drafts[..<targetIndex],
        currentE1RMKg: currentE1RMKg
      )
    } else {
      baseOutcome = fallbackSuggestionOutcome(
        target: target, priorDrafts: drafts[..<targetIndex],
        lastLoggedWeightKg: lastLoggedWeightKg)
    }
    guard let suggestion = baseOutcome.suggestion else { return baseOutcome }
    return suggestionOutcome(suggestion, for: target)
  }
  private nonisolated static func suggestionOutcome(
    _ suggestion: SetWeightSuggestion,
    for target: SetRowDraft
  ) -> SetWeightSuggestionOutcome {
    // Seed case: nothing logged yet. Rebuild case: the camera flow persists the
    // untouched seed into actualWeight (SetEntrySheet onWillPick) and the sheet
    // re-inits, so an incomplete set whose actual still equals the suggestion
    // is still in the suggested state; any other actual means the student took
    // over and the annotation must not resurface.
    if target.actualWeight == nil {
      return SetWeightSuggestionOutcome(suggestion: suggestion, unavailableReason: nil)
    }
    if !target.completed, target.actualWeight == suggestion.weightKg {
      return SetWeightSuggestionOutcome(suggestion: suggestion, unavailableReason: nil)
    }
    return .unavailableWithoutReason
  }
  private nonisolated static func mainLiftSuggestionOutcome(
    target: SetRowDraft,
    priorDrafts: ArraySlice<SetRowDraft>,
    currentE1RMKg: Double?
  ) -> SetWeightSuggestionOutcome {
    guard let targetRPE = target.prescribed.rpe else {
      return SetWeightSuggestionOutcome(
        suggestion: nil,
        unavailableReason: .missingPrescribedRPE
      )
    }
    guard let targetReps = target.prescribed.reps ?? target.prescribed.repsMax else {
      return SetWeightSuggestionOutcome(
        suggestion: nil,
        unavailableReason: .missingPrescribedReps
      )
    }
    guard (1...12).contains(targetReps) else {
      return SetWeightSuggestionOutcome(
        suggestion: nil,
        unavailableReason: .prescribedRepsOutsideSupportedRange
      )
    }
    let targetRPEDouble = NSDecimalNumber(decimal: targetRPE).doubleValue
    let rpeReason: SetWeightSuggestionUnavailableReason? =
      targetRPEDouble < 5
      ? .prescribedRPEBelowSupportedRange
      : targetRPEDouble > 10 ? .prescribedRPEAboveSupportedRange : nil
    guard rpeReason == nil else {
      return SetWeightSuggestionOutcome(suggestion: nil, unavailableReason: rpeReason)
    }
    let suggestion = mainLiftSuggestion(
      target: target,
      targetReps: targetReps,
      targetRPE: targetRPE,
      priorDrafts: priorDrafts,
      currentE1RMKg: currentE1RMKg
    )
    return SetWeightSuggestionOutcome(
      suggestion: suggestion,
      unavailableReason: suggestion == nil ? .noEligibleE1RMHistory : nil
    )
  }

  private nonisolated static func fallbackSuggestionOutcome(
    target: SetRowDraft,
    priorDrafts: ArraySlice<SetRowDraft>,
    lastLoggedWeightKg: Decimal?
  ) -> SetWeightSuggestionOutcome {
    let suggestion = fallbackSuggestion(
      target: target,
      priorDrafts: priorDrafts,
      lastLoggedWeightKg: lastLoggedWeightKg
    )
    return SetWeightSuggestionOutcome(
      suggestion: suggestion,
      unavailableReason: suggestion == nil ? .noExerciseHistory : nil
    )
  }

  /// Main lifts: same-day set with the identical prescription continues,
  /// otherwise reverse the RTS table from the current e1RM.
  private nonisolated static func mainLiftSuggestion(
    target: SetRowDraft,
    targetReps: Int,
    targetRPE: Decimal,
    priorDrafts: ArraySlice<SetRowDraft>,
    currentE1RMKg: Double?
  ) -> SetWeightSuggestion? {
    let previous = priorDrafts.reversed().first { candidate in
      candidate.exerciseID == target.exerciseID
        && candidate.completed
        && !candidate.failed
        && candidate.actualWeight.map { $0 > 0 } == true
        && (candidate.prescribed.reps ?? candidate.prescribed.repsMax) == targetReps
        && candidate.prescribed.rpe == targetRPE
    }
    if let previousWeight = previous?.actualWeight {
      return SetWeightSuggestion(weightKg: previousWeight, basis: .previousSet)
    }
    guard let currentE1RMKg,
      let rawWeight = E1RMCalculator.suggestedWeight(
        e1RM: currentE1RMKg,
        reps: targetReps,
        rpe: NSDecimalNumber(decimal: targetRPE).doubleValue
      )
    else { return nil }
    // Forward e1RMs are quotients (weight / intensity), so reversing can land
    // a hair under the exact multiple (49.999…); nudge before flooring or the
    // suggestion drops a whole 2.5 step.
    guard let roundedWeight = SetWeightSuggestionRounding.roundedDownToPlateStep(rawWeight) else {
      return nil
    }
    return SetWeightSuggestion(weightKg: roundedWeight, basis: .e1RM(currentE1RMKg))
  }

  private nonisolated static func anchorSuggestionOutcome(
    percentage: Decimal,
    target: SetRowDraft,
    drafts: [SetRowDraft],
    currentE1RMKg: Double?,
    registeredOneRMKg: Decimal?
  ) -> SetWeightSuggestionOutcome {
    let resolution = PctAnchorResolver.resolve(
      PctAnchorResolver.input(
        for: target, in: drafts, percentage: percentage,
        currentE1RMKg: currentE1RMKg, registeredOneRMKg: registeredOneRMKg))
    guard let resolvedKg = resolution.resolvedKg else {
      return SetWeightSuggestionOutcome(
        suggestion: nil,
        unavailableReason: unavailableReason(for: resolution.source)
      )
    }
    let basis: SetWeightSuggestion.Basis =
      target.prescribed.topSetDropKg == nil ? .percentage(resolution.source) : .topSetDrop
    return suggestionOutcome(
      SetWeightSuggestion(weightKg: resolvedKg, basis: basis),
      for: target
    )
  }

  private nonisolated static func unavailableReason(
    for source: PctAnchorResolutionSource
  ) -> SetWeightSuggestionUnavailableReason? {
    guard case .unresolved(let reason) = source else { return nil }
    switch reason {
    case .unsupportedExercise:
      return .unsupportedPercentageExercise
    case .missingRegisteredOneRM:
      return .missingRegisteredOneRM
    case .topSetNotCompleted:
      return .topSetNotCompleted
    }
  }

  /// Variations / accessories never get e1RM math: today's most recent
  /// completed set of the exercise (any prescription) continues, otherwise
  /// the last logged weight from an earlier session.
  private nonisolated static func fallbackSuggestion(
    target: SetRowDraft,
    priorDrafts: ArraySlice<SetRowDraft>,
    lastLoggedWeightKg: Decimal?
  ) -> SetWeightSuggestion? {
    let previous = priorDrafts.reversed().first { candidate in
      candidate.exerciseID == target.exerciseID
        && candidate.completed
        && !candidate.failed
        && candidate.actualWeight.map { $0 > 0 } == true
    }
    if let previousWeight = previous?.actualWeight {
      return SetWeightSuggestion(weightKg: previousWeight, basis: .previousSet)
    }
    guard let lastLoggedWeightKg, lastLoggedWeightKg > 0 else { return nil }
    return SetWeightSuggestion(weightKg: lastLoggedWeightKg, basis: .lastLogged)
  }

  /// Lookback window for the variation/accessory "last logged weight" fill.
  /// Ends one second BEFORE the viewed day's start — the range is inclusive
  /// (and the backend widens the end to a full day), so ending at 00:00 would
  /// leak the viewed day's own logs in; that day is covered by drafts instead.
  /// Bounds follow the device-local day; exact UTC wire-day alignment rides
  /// the gym-day day-boundary spec.
  nonisolated static func lastWeightHistoryRange(before dayDate: Date) -> ClosedRange<Date> {
    let dayStart = dayRange(containing: dayDate).lowerBound
    let lowerBound = dayStart.addingTimeInterval(-Double(lastWeightLookbackDays) * 86_400)
    return lowerBound...dayStart.addingTimeInterval(-1)
  }

  nonisolated static var lastWeightLookbackDays: Int { 84 }

  /// planExerciseID → catalog exerciseID for logs that predate the
  /// `StudentSetLog.exerciseID` field (legacy/demo rows).
  nonisolated static func planExerciseMap(
    plan: StudentPlanView?, day: StudentPlanDay
  ) -> [UUID: UUID] {
    var map: [UUID: UUID] = [:]
    for exercise in (plan?.days.flatMap(\.exercises) ?? []) + day.exercises {
      map[exercise.id] = exercise.exercise.id
    }
    return map
  }

  static func makeDrafts(
    for day: StudentPlanDay,
    existingLogs: [StudentSetLog],
    suggestions: [SetWeightSuggestionRecord] = [],
    historyWeightPrefillEnabled: Bool = historyWeightPrefillEnabledByDefault,
    accessoryHistory: [UUID: [Int: StudentSetLog]] = [:],
    onboardingProfile: OnboardingProfile? = nil
  ) -> [SetRowDraft] {
    day.exercises.flatMap { exercise in
      exercise.prescribedSets.map { set in
        AccessoryWeightHistory.apply(
          to: makeDraft(
            exercise: exercise, set: set, existingLogs: existingLogs,
            completedAt: day.completedAt,
            suggestions: historyWeightPrefillEnabled ? suggestions : [],
            onboardingProfile: onboardingProfile),
          previousWeight: accessoryHistory[exercise.id]?[set.setIndex]?.weightKg)

      } + StudentAddedRows.restoredExtras(exercise: exercise, logs: existingLogs)
    }
  }

  static func makeDraft(
    exercise: StudentPlanExercise,
    set: PrescribedSet,
    existingLogs: [StudentSetLog],
    completedAt: Date? = nil,
    suggestions: [SetWeightSuggestionRecord] = [],
    onboardingProfile: OnboardingProfile? = nil
  ) -> SetRowDraft {
    let log = existingLogs.first {
      $0.planExerciseID == exercise.id && $0.setIndex == set.setIndex
    }
    // A cached unfinished edit may predate the completion in the plan.
    let fill = set.planFill(replacing: log, completedAt: completedAt)
    let existingLog = fill == nil ? log : nil
    // "Mark all done" saved the student's numbers; a silent finish saved the prescription.
    let values = fill == "hold" ? log : existingLog
    let suggestedWeight: Decimal?
    if !set.isFailure, set.topSetDropKg == nil, set.allowsWeightSuggestion,
      case .rpe = set.intensity
    {
      suggestedWeight = suggestions.first { $0.planSetID == set.id }?.weightKg
    } else {
      suggestedWeight = nil
    }
    return SetRowDraft(
      id: set.id,
      planExerciseID: exercise.id, rowKey: exercise.rowKey,
      exerciseID: exercise.exercise.id,
      exerciseName: exercise.exercise.name,
      exerciseNameEn: exercise.exercise.nameEn,
      isCatalogExercise: exercise.exercise.createdByCoachID == nil,
      isAccessory: AccessoryClassification.isAccessory(
        exerciseType: exercise.exercise.exerciseType),
      isMainLift: exercise.exercise.exerciseType == .mainLift,
      liftFamily: resolveCompetitionFamily(
        exercise: exercise.exercise,
        onboarding: onboardingProfile
      ),
      planExerciseSortOrder: exercise.sequenceIndex,
      prescribed: set,
      actualWeight: values == nil ? (set.weightKg ?? suggestedWeight) : values?.weightKg,
      actualReps: set.initialReps(values),
      actualRPE: values == nil ? set.initialRPE : values?.rpe,
      actualRIR: values == nil ? set.initialRIR : values?.actualRIR,
      completed: existingLog?.completed ?? (fill != nil),
      failed: existingLog?.failed ?? false,
      filledBy: existingLog?.filledBy ?? fill,
      assumed: existingLog?.assumed ?? (fill != nil),
      loggedSetID: existingLog?.id,
      recordedAt: existingLog?.loggedAt, loggedDate: existingLog?.loggedDate
    )
  }

  private func registeredOneRMKg(for family: LiftFamily?) -> Decimal? {
    guard let family else { return nil }
    switch family {
    case .squat:
      return onboardingProfile?.squat1RMKg
    case .bench:
      return onboardingProfile?.bench1RMKg
    case .deadlift:
      return onboardingProfile?.deadlift1RMKg
    }
  }
}

extension PrescribedSet {
  // Newly visible targets must not become the student's recorded effort.
  private var seedsEffort: Bool { weightRange == nil && !isCanonicalBodyweight }
  var initialRPE: Decimal? { seedsEffort ? rpe : nil }
  var initialRIR: Int? {
    guard seedsEffort, case .rir(let value) = intensity else { return nil }
    return value
  }
}

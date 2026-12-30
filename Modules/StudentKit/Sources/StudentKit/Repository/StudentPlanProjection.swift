import CoreModels
import Foundation
import Networking

/// `internal` so unit tests can exercise the backend projection directly.
enum StudentPlanProjection {
  static func project(detail: PlanWithChildrenDTO, catalog: [Exercise]) -> StudentPlanView {
    let skips = Dictionary(
      detail.days.compactMap { day in day.daySkip.map { (day.id, $0) } },
      uniquingKeysWith: { first, _ in first })
    var result = project(tree: detail.toDomain(), catalog: catalog, weekIndex: 1)
      .updatingDates { day in
        var day = day
        day.skip = skips[day.id]
        return day
      }
    result.dateWindow = detail.dateWindow
    result.actualCompletionDateEnabled = detail.actualCompletionDateEnabled
    result.daySkipEnabled = detail.daySkipEnabled
    return result
  }

  private struct Prescription {
    let weightKg: Decimal?
    var weightRange: ClosedRange<Decimal>?
    let intensity: PrescribedIntensity?
    let percentageAnchor: PercentageAnchor?
  }

  static func project(
    tree: TrainingPlanTree,
    catalog: [Exercise],
    weekIndex: Int
  ) -> StudentPlanView {
    let exerciseByID = Dictionary(catalog.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
    let exercisesByDay = Dictionary(grouping: tree.exercises, by: \.planDayID)
    let setsByExercise = Dictionary(grouping: tree.sets, by: \.planExerciseID)
    let firstScheduledDate = alignedStartDate(
      tree.plan.startDate,
      anchorWeekday: tree.plan.anchorWeekday
    )
    let days =
      tree.days.map { day in
        studentDay(
          day,
          firstScheduledDate: firstScheduledDate,
          planExercises: exercisesByDay[day.id] ?? [],
          setsByExercise: setsByExercise,
          exerciseByID: exerciseByID
        )
      }
      .sorted(by: StudentPlanSequence.precedes)

    return StudentPlanView(
      cycleID: tree.plan.id,
      weekIndex: days.first(where: { $0.completedAt == nil })?.weekNumber
        ?? days.last?.weekNumber
        ?? weekIndex,
      startDate: tree.plan.startDate,
      endDate: tree.plan.endDate,
      planKind: tree.plan.kind,
      publishedAt: tree.plan.publishedAt,
      totalShiftDays: tree.plan.totalShiftDays,
      latestShiftCreatedAt: tree.plan.latestShiftCreatedAt,
      days: days
    )
  }

  private static func studentDay(
    _ day: PlanDay,
    firstScheduledDate: Date,
    planExercises: [PlanExercise],
    setsByExercise: [UUID: [PlanSet]],
    exerciseByID: [UUID: Exercise]
  ) -> StudentPlanDay {
    let exercises =
      planExercises
      .sorted { $0.sortOrder < $1.sortOrder }
      .compactMap { planExercise -> StudentPlanExercise? in
        guard let exercise = exerciseByID[planExercise.exerciseID] else { return nil }
        return StudentPlanExercise(
          id: planExercise.id, rowKey: planExercise.rowKey,
          exercise: exercise,
          sequenceIndex: planExercise.sortOrder,
          prescribedSets: (setsByExercise[planExercise.id] ?? [])
            .filter { $0.setNumber >= 1 }
            .sorted { $0.setNumber < $1.setNumber }
            .enumerated().map { index, set in
              // v3 logs use sorted positions, while a reference addresses the wire number.
              let position = planExercise.rowKey == nil ? set.setNumber - 1 : index
              return prescribedSet(set, position: position, isAccessory: exercise.isAccessory)
            },
          notes: planExercise.notes, tempo: planExercise.tempo
        )
      }
    return StudentPlanDay(
      id: day.id,
      weekNumber: day.weekNumber,
      dayOfWeek: day.dayOfWeek,
      sortOrder: day.sortOrder,
      date: scheduledDate(for: day, firstScheduledDate: firstScheduledDate),
      coachDate: day.coachDate,
      shiftedToDate: day.shiftedToDate,
      completedAt: day.completedAt,
      actualCompletionDate: day.actualCompletionDate,
      completionSource: day.completionSource,
      warmup: day.warmup?.resolvingNames(in: exerciseByID), exercises: exercises
    )
  }

  private static func prescribedSet(
    _ planSet: PlanSet, position: Int, isAccessory: Bool
  ) -> PrescribedSet {
    let prescription = prescription(for: planSet)
    let mode = effectiveLoadMode(for: planSet)
    return PrescribedSet(
      id: planSet.id,
      setIndex: position, setNumber: planSet.setNumber,
      setType: planSet.setType,
      weightKg: prescription.weightKg,
      weightRange: prescription.weightRange,
      usesLegacyBodyweightMarker: planSet.loadMode == nil && mode == .bodyweight,
      intensity: prescription.intensity,
      topSetDropKg: planSet.topSetDropKg,
      refRowKey: planSet.refRowKey, refSetNumber: planSet.refSetNumber,
      refActualKg: planSet.refActualKg, pctLift: planSet.pctLift,
      percentageAnchor: prescription.percentageAnchor,
      loadMode: mode,
      reps: planSet.targetReps,
      repsMax: planSet.targetRepsMax,
      restSeconds: isAccessory ? planSet.restSeconds : restSeconds(for: planSet),
      coachNote: planSet.coachNote,
      filledBy: planSet.filledBy
    )
  }

  private static func effectiveLoadMode(for planSet: PlanSet) -> PlanLoadMode? {
    let isLegacyBodyweight = isLegacyBodyweightProjection(
      loadMode: planSet.loadMode, intensityMode: planSet.intensityMode,
      targetValue: planSet.targetValue, coachNote: planSet.coachNote)
    return planSet.loadMode ?? (isLegacyBodyweight ? .bodyweight : nil)
  }

  private static func prescription(
    for planSet: PlanSet
  ) -> Prescription {
    guard let loadMode = effectiveLoadMode(for: planSet) else {
      return Prescription(
        weightKg: planSet.intensityMode == .weight ? planSet.targetValue : nil,
        intensity: planSet.intensityMode == .rpe
          ? planSet.targetValue.map(PrescribedIntensity.rpe) : nil,
        percentageAnchor: nil
      )
    }

    var intensity: PrescribedIntensity?
    var weightRange: ClosedRange<Decimal>?
    switch loadMode {
    case .percentage:
      intensity = planSet.targetPct.map(PrescribedIntensity.percentage)
    case .rpe:
      intensity = planSet.targetRPE.map(PrescribedIntensity.rpe)
    case .rir:
      intensity = planSet.rirTarget.map(PrescribedIntensity.rir)
    case .rpeRange:
      intensity = range(planSet.rpeLow, planSet.rpeHigh).map {
        PrescribedIntensity.rpeRange($0.0, $0.1)
      }
    case .weightRange, .freeWeight, .bodyweight:
      intensity = independentIntensity(for: planSet)
      if loadMode == .weightRange, let low = planSet.weightLow, let high = planSet.weightHigh,
        low < high
      {
        if intensity == nil {
          intensity = .weightRange(low, high)
        } else {
          weightRange = low...high
        }
      }
    case .fixedWeight:
      intensity =
        planSet.targetRPE.map(PrescribedIntensity.rpe)
        ?? planSet.rirTarget.map(PrescribedIntensity.rir)
    }
    let percentageAnchor =
      planSet.targetPct != nil ? planSet.percentageAnchor ?? .registeredOneRM : nil
    return Prescription(
      weightKg: loadMode == .freeWeight || loadMode == .weightRange ? nil : planSet.targetWeight,
      weightRange: weightRange,
      intensity: intensity,
      percentageAnchor: percentageAnchor
    )
  }

  private static func independentIntensity(for set: PlanSet) -> PrescribedIntensity? {
    set.targetRPE.map(PrescribedIntensity.rpe)
      ?? set.rirTarget.map(PrescribedIntensity.rir)
      ?? set.targetPct.map(PrescribedIntensity.percentage)
      ?? range(set.rpeLow, set.rpeHigh).map { .rpeRange($0.0, $0.1) }
  }

  private static func range(
    _ low: Decimal?, _ high: Decimal?
  ) -> ((Decimal, Decimal))? {
    guard let low, let high else { return nil }
    return (low, high)
  }

  private static func restSeconds(for planSet: PlanSet) -> Int? {
    guard planSet.restSeconds == nil, let loadMode = planSet.loadMode else {
      return planSet.restSeconds
    }
    let rpe: Decimal?
    switch loadMode {
    case .rpe:
      rpe = planSet.targetRPE
    case .rpeRange:
      rpe = planSet.rpeLow
    case .freeWeight, .bodyweight:
      rpe = planSet.targetRPE
    case .weightRange:
      rpe = planSet.targetRPE ?? planSet.rpeLow
    case .percentage, .rir, .fixedWeight:
      rpe = nil
    }
    return RestDefaults.seconds(forRPE: rpe)
  }

  static func scheduledDate(
    for day: PlanDay,
    startDate: Date,
    anchorWeekday: Int?
  ) -> Date {
    scheduledDate(
      for: day,
      firstScheduledDate: alignedStartDate(startDate, anchorWeekday: anchorWeekday)
    )
  }

  private static func alignedStartDate(_ startDate: Date, anchorWeekday: Int?) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? calendar.timeZone
    guard let anchorWeekday, (1...7).contains(anchorWeekday) else { return startDate }
    let calendarWeekday = calendar.component(.weekday, from: startDate)
    let startISOWeekday = ((calendarWeekday + 5) % 7) + 1
    let anchorOffset = (anchorWeekday - startISOWeekday + 7) % 7
    return calendar.date(byAdding: .day, value: anchorOffset, to: startDate) ?? startDate
  }

  private static func scheduledDate(for day: PlanDay, firstScheduledDate: Date) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? calendar.timeZone
    let offset = (day.weekNumber - 1) * 7 + (day.dayOfWeek - 1)
    return calendar.date(byAdding: .day, value: offset, to: firstScheduledDate)
      ?? firstScheduledDate
  }
}

extension PreTrainingWarmup {
  func resolvingNames(in catalog: [UUID: Exercise]) -> Self {
    let resolved = sections.map { section in
      Section(
        section.title,
        exercises: section.exercises.map { item in
          guard let id = item.exerciseID, let exercise = catalog[id] else { return item }
          return Movement(
            exercise.name, volume: item.volume, note: item.note, exerciseID: id,
            nameEn: exercise.nameEn, isCatalog: exercise.createdByCoachID == nil)
        })
    }
    return Self(sections: resolved, doneAt: doneAt)
  }
}

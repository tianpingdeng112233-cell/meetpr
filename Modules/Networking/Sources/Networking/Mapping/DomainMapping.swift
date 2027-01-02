import CoreModels
import Foundation

public struct TrainingPlanTree: Codable, Equatable, Sendable {
  public let plan: TrainingPlan
  public let days: [PlanDay]
  public let exercises: [PlanExercise]
  public let sets: [PlanSet]

  public init(
    plan: TrainingPlan,
    days: [PlanDay],
    exercises: [PlanExercise],
    sets: [PlanSet]
  ) {
    self.plan = plan
    self.days = days
    self.exercises = exercises
    self.sets = sets
  }
}

extension PlanDTO {
  public func toDomain() -> TrainingPlan {
    TrainingPlan(
      id: id,
      coachID: coachID,
      traineeID: traineeID,
      name: name,
      startDate: startDate,
      endDate: endDate,
      planWeeks: planWeeks,
      anchorWeekday: anchorWeekday,
      kind: kind,
      source: source,
      sourceTemplateID: sourceTemplateID,
      status: status,
      totalShiftDays: totalShiftDays,
      latestShiftCreatedAt: latestShiftCreatedAt,
      publishedAt: publishedAt,
      createdAt: createdAt,
      updatedAt: updatedAt
    )
  }
}

extension PlanWithChildrenDTO {
  public func toDomain() -> TrainingPlanTree {
    let mappedDays = days.map { $0.toDomain(warmup: $0.warmup?.resolve(warmupContents)) }
    let mappedExercises = days.flatMap(\.exercises).map { $0.toDomain() }
    let mappedSets = days.flatMap(\.exercises).flatMap(\.sets).map { $0.toDomain() }

    return TrainingPlanTree(
      plan: plan.toDomain(),
      days: mappedDays,
      exercises: mappedExercises,
      sets: mappedSets
    )
  }
}

extension PlanDayDTO {
  public func toDomain(warmup: PreTrainingWarmup? = nil) -> PlanDay {
    PlanDay(
      id: id,
      planID: planID,
      dayOfWeek: dayOfWeek,
      weekNumber: weekNumber,
      sortOrder: sortOrder,
      coachDate: coachDate,
      shiftedToDate: shiftedToDate,
      completedAt: completedAt,
      actualCompletionDate: actualCompletionDate,
      completionSource: completionSource, warmup: warmup
    )
  }
}

extension PlanExerciseDTO {
  public func toDomain() -> PlanExercise {
    PlanExercise(
      id: id,
      rowKey: rowKey,
      planDayID: planDayID,
      exerciseID: exerciseID,
      isMainLift: isMainLift,
      sortOrder: sortOrder,
      notes: notes,
      tempo: tempo
    )
  }
}

extension PlanSetDTO {
  public func toDomain() -> PlanSet {
    PlanSet(
      id: id,
      planExerciseID: planExerciseID,
      setNumber: setNumber,
      targetReps: targetReps,
      targetRepsMax: targetRepsMax,
      intensityMode: intensityMode,
      targetValue: targetValue,
      loadMode: loadMode,
      topSetDropKg: topSetDropKg,
      refRowKey: refRowKey, refSetNumber: refSetNumber, refActualKg: refActualKg,
      pctLift: pctLift,
      targetPct: targetPct,
      percentageAnchor: percentageAnchor,
      targetRPE: targetRPE,
      rirTarget: rirTarget,
      rpeLow: rpeLow,
      rpeHigh: rpeHigh,
      weightLow: weightLow,
      weightHigh: weightHigh,
      targetWeight: targetWeight,
      setType: setType,
      restSeconds: restSeconds,
      coachNote: coachNote,
      filledBy: filledBy,
      createdAt: createdAt
    )
  }
}

extension SetLogDTO {
  public func toDomain(calendar: Calendar = .current) -> StudentSetLog {
    let timestamp = StudentSetLog.resolvedLoggedAt(
      serverLoggedAt: loggedAt, loggedDate: loggedDate, calendar: calendar)
    return StudentSetLog(
      id: id,
      studentID: studentID,
      planExerciseID: planExerciseID,
      exerciseID: exerciseID,
      setIndex: setIndex,
      loggedAt: timestamp,
      planDayNumber: planDayNumber, planWeekNumber: planWeekNumber,
      planSessionID: planSessionID,
      loggedDate: loggedDate,
      weightKg: weightKg,
      reps: reps, toFailure: toFailure,
      rpe: rpe, actualRIR: actualRIR,
      coachRPE: coachRPE,
      completed: completed,
      failed: failed,
      isWarmup: isWarmup,
      filledBy: filledBy, assumed: assumed,
      isSyntheticLoggedAt: timestamp != loggedAt
    )
  }
}

extension FeedbackDTO {
  public func toDomain() -> CoachFeedback {
    CoachFeedback(
      id: id,
      coachID: coachID,
      studentID: studentID,
      dayDate: dayDate,
      planExerciseID: planExerciseID,
      videoID: videoID,
      video: video?.toDomain(),
      removed: removed,
      text: text,
      postedAt: postedAt,
      readAt: readAt
    )
  }
}

extension FeedbackVideoDTO {
  public func toDomain() -> CoachFeedbackVideo {
    CoachFeedbackVideo(
      id: id,
      exerciseName: exerciseName,
      exerciseNameEn: exerciseNameEn,
      setIndex: setIndex,
      weightKg: weightKg,
      reps: reps, toFailure: toFailure,
      rpe: rpe,
      loggedAt: loggedAt,
      durationSeconds: durationSeconds,
      posterURL: posterURL
    )
  }
}

extension VideoMarkerDTO {
  public func toDomain() -> VideoMarker {
    VideoMarker(
      id: id,
      videoID: videoID,
      coachID: coachID,
      timeMilliseconds: timeMs,
      level: level,
      note: note,
      createdAt: createdAt,
      attachmentID: attachmentID,
      annotationURL: annotationURL,
      annotationExpiresIn: annotationExpiresIn
    )
  }
}

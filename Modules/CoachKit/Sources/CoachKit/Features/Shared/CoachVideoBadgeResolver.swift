import ChatUI
import CoreModels
import DesignSystem
import Foundation
import RepositoryContracts

enum CoachVideoBadgeResolver {
  static func studentVideo(
    _ video: StudentVideo,
    planDays: [StudentPlanDay],
    logs: [StudentSetLog]
  ) -> VideoBadgeInfo {
    let exercise = video.planExerciseID.flatMap { planExerciseID in
      planDays.lazy.flatMap(\.exercises).first { $0.id == planExerciseID }
    }
    let log = video.setLogID.flatMap { setLogID in
      logs.first { $0.id == setLogID }
    }
    return VideoBadgeInfo(
      exerciseName: exercise.map { CoachLocalization.exerciseName($0.exercise) },
      weightKg: log?.weightKg.map { NSDecimalNumber(decimal: $0).doubleValue },
      reps: log?.reps,
      setType: log?.setType(in: exercise, videoFlag: video.toFailure),
      rpe: log?.rpe.map { NSDecimalNumber(decimal: $0).doubleValue },
      setOrdinal: log.map {
        SetIndexDisplay.number(forZeroBasedIndex: $0.setIndex)
      }
    )
  }

  static func pendingVideo(
    _ item: PendingVideoItem,
    setInfo: VideoSetInfo?
  ) -> VideoBadgeInfo {
    VideoBadgeInfo(
      exerciseName: item.exerciseName.map {
        CoachLocalization.exerciseName($0, isCatalog: item.isCatalogExercise)
      },
      weightKg: setInfo?.weightKg,
      reps: setInfo?.reps, setType: setInfo?.setType,
      rpe: setInfo?.rpe,
      setOrdinal: setInfo?.displaySetNumber
    )
  }
}

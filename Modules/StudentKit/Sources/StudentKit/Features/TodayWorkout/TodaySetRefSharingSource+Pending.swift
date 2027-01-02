import ChatUI
import CoreModels
import DesignSystem
import Foundation

extension TodaySetRefSharingSource {
  func pendingVideo(
    _ attachment: VideoAttachment, exercise: StudentPlanExercise, set: PrescribedSet,
    dayDate: String
  ) -> SetRefShareVideo {
    SetRefShareVideo(
      state: Self.shareVideoState(attachment.status),
      boundSource: {
        guard
          let record = await videoManager.attachments(studentID: studentID)
            .first(where: { $0.id == attachment.id }), record.pendingDraftID == nil,
          record.status == .uploaded
        else { return nil }
        let range = WorkoutDatePolicy.gymDayRange(
          containing: attachment.recordedAt, calendar: calendar)
        guard
          let log = try? await logs.fetchLogs(studentID: studentID, in: range)
            .first(where: {
              $0.id == record.setLogID && $0.planExerciseID == exercise.id
                && $0.setIndex == set.setIndex
            })
        else { return nil }
        return SetRefSourceSnapshot(
          source: .logged, exerciseName: exercise.exercise.name,
          setNumber: SetIndexDisplay.number(forZeroBasedIndex: log.setIndex),
          setTotal: exercise.prescribedSets.count, weightKg: log.weightKg.map(Self.decimalSource),
          reps: log.sharedReps(for: set.setType), repsMax: nil,
          rpe: log.rpe.map(Self.decimalSource),
          dayDate: dayDate, setLogId: log.id, planSetId: nil)
      },
      resolve: {
        await Self.resolveVideoSelection(
          manager: videoManager, studentID: studentID, attachmentID: attachment.id)
      })
  }

}

extension StudentSetLog {
  func sharedReps(for type: SetType) -> Int? {
    if type.isFailure && !completed && !failed { return nil }
    return type.enteredReps(reps)
  }
}

extension SharingLogs {
  func recorded(in range: ClosedRange<Date>, calendar: Calendar) -> Set<UUID> {
    let day = StudentSetLog.gymDay(of: range.lowerBound, calendar: calendar)
    let date = TodaySetRefSharingSource.dayDate(day, calendar: calendar)
    func matches(_ loggedDate: String?, _ loggedAt: Date) -> Bool {
      loggedDate.map { $0 == date } ?? range.contains(loggedAt)
    }
    let planned = rows.filter {
      !$0.assumed && ($0.completed || $0.failed) && matches($0.loggedDate, $0.loggedAt)
    }.map(\.id)
    let extra = added.filter {
      !$0.assumed && ($0.completed || $0.failed) && matches($0.loggedDate, $0.loggedAt)
    }.map(\.id)
    let detached = unassigned.filter {
      $0.assumed != true && ($0.completed || $0.failed == true)
        && matches($0.loggedDate, $0.loggedAt)
    }.map(\.id)
    return Set(planned + extra + detached)
  }
}

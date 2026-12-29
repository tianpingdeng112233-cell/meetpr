import Analytics
import Foundation

/// Created with the business target, before export. No telemetry exists until
/// the student confirms upload and the current login permits observation.
final class VideoSubmission: @unchecked Sendable {
  struct Target: Sendable {
    let setID: UUID?
    let planExerciseID: UUID?
    let planDayID: UUID?
    let exerciseID: UUID?
    let index: Int
    let logID: UUID?
  }

  struct Receipt: Sendable {
    let owner: UUID
    let id: UUID
    let recorder: StudentRecorder

    func fail() {
      recorder.record(.delivery, ["stage": .enumCase("failed"), "send_id": .id(id)])
    }
  }

  let speedSet: BarSpeedSet?
  @MainActor var speedRecord: BarSpeedRecord?
  private let studentID: UUID
  private let target: Target?
  private let observer: VideoUploadManager.DeliveryObserver
  private let lock = NSLock()
  private var receipt: Receipt?
  private var isConfirmed = false

  init(
    studentID: UUID, target: Target?, speedSet: BarSpeedSet? = nil,
    observer: @escaping VideoUploadManager.DeliveryObserver = {
      Analytics.shared.deliveryRecorder(for: $0)
    }
  ) {
    self.speedSet = BarSpeedAccess.enabled ? speedSet : nil
    self.studentID = studentID
    self.target = target
    self.observer = observer
  }

  func confirm() {
    lock.withLock {
      guard !isConfirmed else { return }
      isConfirmed = true
      guard let (owner, recorder) = observer(studentID) else { return }
      let send = Receipt(owner: owner, id: UUID(), recorder: recorder)
      receipt = send
      var props: StudentProperties = [
        "send_id": .id(send.id), "stage": .enumCase("confirm"),
        "offset_min": .int(TimeZone.current.secondsFromGMT() / 60),
      ]
      props["set_id"] = target?.setID.map(AnalyticsValue.id)
      props["plan_exercise_id"] = target?.planExerciseID.map(AnalyticsValue.id)
      props["plan_day_id"] = target?.planDayID.map(AnalyticsValue.id)
      props["exercise_id"] = target?.exerciseID.map(AnalyticsValue.id)
      props["set_log_id"] = target?.logID.map(AnalyticsValue.id)
      if let target, target.index >= 0 { props["set_index"] = .int(target.index) }
      recorder.record(.delivery, props)
    }
  }

  func consume() -> Receipt? {
    lock.withLock {
      defer {
        receipt = nil
        isConfirmed = false
      }
      return receipt
    }
  }
}

extension TodayWorkoutSetRowDraft {
  var submissionTarget: VideoSubmission.Target {
    VideoSubmission.Target(
      setID: isStudentAdded || isExtra || isWarmup ? nil : prescribed.id,
      planExerciseID: isStudentAdded ? nil : planExerciseID,
      planDayID: studentAddedDayID, exerciseID: isStudentAdded ? exerciseID : nil,
      index: prescribed.setIndex, logID: loggedSetID)
  }
}

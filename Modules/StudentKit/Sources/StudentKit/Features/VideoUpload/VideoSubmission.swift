import Analytics
import Foundation
import Networking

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
  private let buildTrack: MeetPRBuildTrack
  private let observer: VideoUploadManager.DeliveryObserver
  private let lock = NSLock()
  private var receipt: Receipt?
  private var isConfirmed = false
  private var preloadRequestID = 0
  private var preview: (url: URL, fps: VideoDeliveryFrameRate)?

  init(
    studentID: UUID, target: Target?, speedSet: BarSpeedSet? = nil,
    buildTrack: MeetPRBuildTrack = BuildConfig.buildTrack,
    observer: @escaping VideoUploadManager.DeliveryObserver = {
      Analytics.shared.deliveryRecorder(for: $0)
    }
  ) {
    self.speedSet = BarSpeedAccess.enabled ? speedSet : nil
    self.studentID = studentID
    self.target = target
    self.buildTrack = buildTrack
    self.observer = observer
  }

  // A submission can outlive a retake or a new album selection.
  func preloadFrameRate(
    from url: URL,
    read: @Sendable (URL) async -> VideoDeliveryFrameRate = {
      await VideoDeliveryFrameRate.read(from: $0)
    }
  ) async {
    guard buildTrack == .china, !Task.isCancelled else { return }
    let requestID = lock.withLock {
      preloadRequestID += 1
      preview = nil
      return preloadRequestID
    }
    let fps = await read(url)
    lock.withLock {
      guard requestID == preloadRequestID, !Task.isCancelled else { return }
      preview = (url, fps)
    }
  }

  // Direct use of a recording bypasses trim. Trim sessions supply their own source.
  func confirm(source: TrimMeasurement.Source = .camera, sourceURL: URL? = nil) {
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
      let fps = preview.flatMap { $0.url == sourceURL ? $0.fps : nil } ?? .unknown
      Self.addVideoProperties(to: &props, source: source, fps: fps, buildTrack: buildTrack)
      recorder.record(.delivery, props)
    }
  }

  static func addVideoProperties(
    to props: inout StudentProperties, source: TrimMeasurement.Source,
    fps: VideoDeliveryFrameRate, buildTrack: MeetPRBuildTrack
  ) {
    guard buildTrack == .china else { return }
    props["source"] = .enumCase(source.rawValue)
    props["fps"] = .enumCase(fps.rawValue)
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

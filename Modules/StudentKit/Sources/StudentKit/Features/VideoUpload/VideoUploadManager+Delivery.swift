import Analytics
import CoreModels
import Foundation
import Networking

extension VideoUploadManager {
  typealias DeliveryObserver = @Sendable (UUID) -> (UUID, StudentRecorder)?

  func observeDeliveries(
    buildTrack: MeetPRBuildTrack = BuildConfig.buildTrack, _ observe: @escaping DeliveryObserver
  ) {
    deliveryBuildTrack = buildTrack
    deliveryObserver = observe
  }

  // No generation or account in common with the confirmation means no correlation.
  // The upload record and its retry machinery remain independent of this marker.
  private func deliveryKey(_ owner: UUID, _ id: UUID) -> String {
    "meetpr.delivery.\(owner.uuidString).\(id.uuidString)"
  }

  func retainReceipt(_ receipt: VideoSubmission.Receipt?, id: UUID, student: UUID) {
    guard let receipt, let (owner, _) = deliveryObserver(student), owner == receipt.owner else {
      return
    }
    UserDefaults.standard.set(receipt.id.uuidString, forKey: deliveryKey(owner, id))
  }

  func confirmedVideo(
    _ id: UUID, student: UUID, log: UUID?, slot: VideoAttachment.SetSlot? = nil
  ) {
    guard let (owner, recorder) = deliveryObserver(student) else { return }
    let sendID = UUID()
    var props: StudentProperties = [
      "send_id": .id(sendID), "stage": .enumCase("confirm"),
      "offset_min": .int(TimeZone.current.secondsFromGMT() / 60),
    ]
    props["set_log_id"] = log.map(AnalyticsValue.id)
    props["plan_exercise_id"] = slot.map { .id($0.planExerciseID) }
    if let slot, slot.setIndex >= 0 { props["set_index"] = .int(slot.setIndex) }
    VideoSubmission.addVideoProperties(
      to: &props, source: .album, fps: .unknown, buildTrack: deliveryBuildTrack)
    UserDefaults.standard.set(sendID.uuidString, forKey: deliveryKey(owner, id))
    recorder.record(.delivery, props)
  }

  func delivery(_ stage: String, _ record: VideoAttachment) {
    guard let (owner, recorder) = deliveryObserver(record.studentID) else { return }
    let key = deliveryKey(owner, record.id)
    guard let sendID = UserDefaults.standard.string(forKey: key).flatMap(UUID.init(uuidString:))
    else { return }
    var props: StudentProperties = [
      "send_id": .id(sendID), "stage": .enumCase(stage),
      "offset_min": .int(TimeZone.current.secondsFromGMT() / 60),
    ]
    if record.pendingDraftID == nil { props["set_log_id"] = .id(record.setLogID) }
    props["attachment_id"] = record.remoteAttachmentID.map(AnalyticsValue.id)
    recorder.record(.delivery, props)
    if stage == "removed" || stage == "replaced" {
      UserDefaults.standard.removeObject(forKey: key)
    }
  }

  func mediaStage(_ stage: MediaUploadStage, _ record: VideoAttachment) {
    guard let (_, recorder) = deliveryObserver(record.studentID) else { return }
    recorder.send(
      .mediaUpload,
      [
        "stage": .enumCase(stage.rawValue),
        "context": .enumCase(MediaUploadContext.setLog.rawValue),
        "bytes": .int(Int(clamping: record.sizeBytes)),
      ])
  }
}

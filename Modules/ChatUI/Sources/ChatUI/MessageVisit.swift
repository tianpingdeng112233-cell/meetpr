import Analytics
import Foundation

public struct MessageVisit: Sendable {
  private let recorder: StudentRecorder
  private var props: StudentProperties
  private var submitted = false

  public func confirmed() -> MessageVisit {
    guard !submitted else { return self }
    var copy = self
    copy.submitted = true
    copy.record("confirm")
    return copy
  }

  public init?(
    kind: String, recorder: StudentRecorder? = Analytics.shared.student,
    context: StudentProperties = [:]
  ) {
    guard let recorder else { return nil }
    self.recorder = recorder
    props = context
    props["kind"] = .enumCase(kind)
    props["visit_id"] = .id(UUID())
  }

  public func record(_ stage: String, messageID: UUID? = nil, uploadFailed: Bool = false) {
    var event = props
    event["stage"] = .enumCase(stage)
    event["message_id"] = messageID.map(AnalyticsValue.id)
    event["offset_min"] = .int(TimeZone.current.secondsFromGMT() / 60)
    if uploadFailed { event["attachment"] = .enumCase("failed") }
    if stage == "accepted", event["attachment"] != nil, event["attachment"] != .enumCase("none") {
      event["attachment"] = .enumCase("included")
    }
    recorder.record(.message, event)
  }

  mutating func coverage(_ selection: SetRefSelection?) {
    props["plan_day_id"] = selection?.planDayID.map(AnalyticsValue.id)
    var event = props
    event["stage"] = .enumCase("coverage")
    if let selection {
      let total = selection.loggedIDs.count
      let visible = selection.visible
      let value =
        total == 0 ? "no_records" : visible == 0 ? "none" : visible == total ? "all" : "partial"
      event["coverage"] = .enumCase(value)
      event["total"] = .int(total)
      event["visible"] = .int(visible)
    } else {
      event["coverage"] = .enumCase("load_failed")
    }
    recorder.record(.message, event)
  }

  mutating func bound(to id: UUID) {
    props["set_id"] = nil
    props["set_log_id"] = .id(id)
    props["is_logged"] = .bool(true)
  }

  mutating func select(_ candidate: SetRefShareCandidate, explicit: Bool) {
    props["plan_exercise_id"] = candidate.exerciseID.map(AnalyticsValue.id)
    props["set_id"] = candidate.source.planSetId.map(AnalyticsValue.id)
    props["set_log_id"] = candidate.source.setLogId.map(AnalyticsValue.id)
    props["is_logged"] = .bool(candidate.source.setLogId != nil)
    let attachment: String =
      switch candidate.video?.state {
      case .none: "none"
      case .ready: "included"
      case .failed: "failed"
      case .uploading: "pending"
      }
    props["attachment"] = .enumCase(attachment)
    if explicit { record("selected") }
  }
}

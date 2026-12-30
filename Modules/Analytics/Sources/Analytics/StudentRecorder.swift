import Foundation

public typealias StudentProperties = [String: AnalyticsValue]

public enum StudentAction: String, Sendable {
  case fieldEdit = "field_edit"
  case completion, review
  case setResult = "set_result"
  case fill, timer, camera, trim, album, delivery, feedback, message

  static let keys: Set<String> = [
    "action", "plan_day_id", "plan_exercise_id", "exercise_id", "set_id", "set_log_id",
    "set_index", "operation_id", "offset_min", "field", "source", "direction", "count",
    "is_reverted", "is_corrected", "method", "affected", "outcome", "stage", "kind",
    "preset_sec", "start_sec", "delta_sec", "setting", "is_enabled", "lens", "duration_ms",
    "edge", "removed", "send_id", "attachment_id", "entry", "feedback_id", "marker_id",
    "open_id", "phase", "message_id", "client_id", "visit_id", "coverage", "attachment",
    "is_logged", "total", "visible", "fps",
  ]
}

/// Captured at the start of an operation. Its callbacks never rebind to another login.
public struct StudentRecorder: Sendable {
  public let send: @Sendable (AnalyticsEvent, StudentProperties) -> Void
  public init(send: @escaping @Sendable (AnalyticsEvent, StudentProperties) -> Void) {
    self.send = send
  }

  public func record(_ action: StudentAction, _ props: StudentProperties) {
    var event = props
    event["action"] = .enumCase(action)
    send(.studentAction, event)
  }
}

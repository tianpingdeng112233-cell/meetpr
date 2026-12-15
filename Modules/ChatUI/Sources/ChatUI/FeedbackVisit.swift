import Analytics
import CoreModels
import Foundation

/// One explicit opening. Automatic playback, marker refresh and read receipts
/// never select a marker or qualify as an intentional text read.
@MainActor
public final class FeedbackVisit {
  private let recorder: StudentRecorder
  private let context: StudentProperties
  private var recorded: Set<String> = []

  public init?(
    item: CoachFeedback, entry: String, recorder: StudentRecorder? = Analytics.shared.student
  ) {
    guard let recorder, !item.isRemoved else { return nil }
    self.recorder = recorder
    var props: StudentProperties = [
      "entry": .enumCase(entry), "open_id": .id(UUID()), "feedback_id": .id(item.id),
      "offset_min": .int(TimeZone.current.secondsFromGMT() / 60),
    ]
    props["plan_exercise_id"] = item.planExerciseID.map(AnalyticsValue.id)
    props["attachment_id"] = item.videoID.map(AnalyticsValue.id)
    context = props
  }

  public func record(_ stage: String, kind: String, markerID: UUID? = nil, duration: Int? = nil) {
    let key = stage + "." + kind + "." + (markerID?.uuidString ?? "")
    guard recorded.insert(key).inserted else { return }
    var props = context
    props["kind"] = .enumCase(kind)
    props["stage"] = .enumCase(stage)
    props["marker_id"] = markerID.map(AnalyticsValue.id)
    props["duration_ms"] = duration.map(AnalyticsValue.int)
    recorder.record(.feedback, props)
  }

  public func readWhileVisible() async {
    do {
      try await Task.sleep(for: .milliseconds(2001))
      try Task.checkCancellation()
      record("visible_2s", kind: "text")
    } catch {
      // Coverage, a background transition or dismissal cancels this interval.
    }
  }
}

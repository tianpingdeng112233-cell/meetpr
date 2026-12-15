import Analytics
import CoreModels
import Foundation

final class CameraVisit {
  private let recorder: StudentRecorder
  private var context: StudentProperties
  private var started = ProcessInfo.processInfo.systemUptime

  init?(
    recorder: StudentRecorder? = Analytics.shared.student,
    context: @autoclosure () -> StudentProperties
  ) {
    guard let recorder else { return nil }
    self.recorder = recorder
    self.context = context()
    self.context["operation_id"] = .id(UUID())
  }

  convenience init?(slot: VideoAttachment.SetSlot?, log: UUID?) {
    self.init(context: [:])
    context["set_log_id"] = log.map(AnalyticsValue.id)
    context["plan_exercise_id"] = slot.map { .id($0.planExerciseID) }
    if let slot, slot.setIndex >= 0 { context["set_index"] = .int(slot.setIndex) }
  }

  func prepare() {
    started = ProcessInfo.processInfo.systemUptime
    record("open")
  }

  func ready(front: Bool) {
    context["lens"] = .enumCase(front ? "front" : "back")
    record("ready")
    started = ProcessInfo.processInfo.systemUptime
  }

  func flipped(front: Bool) {
    context["lens"] = .enumCase(front ? "front" : "back")
    record("flip")
  }

  func record(_ stage: String) {
    var props = context
    props["stage"] = .enumCase(stage)
    props["offset_min"] = .int(TimeZone.current.secondsFromGMT() / 60)
    if stage == "ready" || stage == "start" {
      props["duration_ms"] = .int(
        max(0, Int((ProcessInfo.processInfo.systemUptime - started) * 1000)))
    }
    recorder.record(.camera, props)
  }
}

final class TrimMeasurement {
  enum Edge: String { case start, end }
  enum Source: String { case camera, album }

  private let recorder: StudentRecorder
  private let source: Source
  private var baseline: VideoTrimSelection?
  private var last: VideoTrimSelection?
  private var count = 0
  private var edges: Set<Edge> = []

  init?(source: Source, recorder: StudentRecorder?) {
    guard let recorder else { return nil }
    self.recorder = recorder
    self.source = source
  }

  func prepare(_ selection: VideoTrimSelection) {
    guard baseline == nil else { return }
    baseline = selection
    last = selection
  }

  func end(_ edge: Edge, selection: VideoTrimSelection) {
    guard baseline != nil, selection != last else { return }
    edges.insert(edge)
    count += 1
    last = selection
  }

  func finish(_ outcome: VideoTrimCompletion.Outcome) {
    let stage: String =
      switch outcome {
      case .saved: "confirm"
      case .cancelled: "exit"
      case .failed: "failed"
      }
    var props: StudentProperties = [
      "stage": .enumCase(stage), "source": .enumCase(source.rawValue),
      "count": .int(count), "is_reverted": .bool(!edges.isEmpty && baseline == last),
      "edge": .enumCase(edges.count == 2 ? "both" : edges.first?.rawValue ?? "none"),
    ]
    if let baseline, let last {
      let difference = baseline.durationSeconds - last.durationSeconds
      let bucket: String =
        switch difference {
        case ...0: "none"
        case ..<5: "lt5"
        case ..<15: "5_15"
        case ..<30: "15_30"
        default: "gte30"
        }
      props["removed"] = .enumCase(bucket)
    }
    recorder.record(.trim, props)
  }
}

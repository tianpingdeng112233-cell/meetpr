import Analytics
import ChatUI
import CoreModels
import DesignSystem
import Foundation

extension TodayWorkoutSetRowDraft {
  func eventContext(day: UUID?) -> StudentProperties {
    var props: StudentProperties = [
      "exercise_id": .id(exerciseID), "offset_min": .int(TimeZone.current.secondsFromGMT() / 60),
    ]
    props["plan_day_id"] = day.map(AnalyticsValue.id)
    if !isStudentAdded { props["plan_exercise_id"] = .id(planExerciseID) }
    if !isStudentAdded && !isExtra && !isWarmup { props["set_id"] = .id(prescribed.id) }
    props["set_log_id"] = loggedSetID.map(AnalyticsValue.id)
    if prescribed.setIndex >= 0 { props["set_index"] = .int(prescribed.setIndex) }
    return props
  }

  fileprivate func value(for field: MeetPRNumberPad.Field) -> Decimal? {
    switch field {
    case .weight: actualWeight
    case .reps: actualReps.map { Decimal($0) }
    case .rpe: isRPEPlaceholder == true ? nil : actualRPE
    case .rir: actualRIR.map { Decimal($0) }
    }
  }

  fileprivate func source(for field: MeetPRNumberPad.Field) -> String {
    if hasSavedRecord { return "restored" }
    if isExtra || isStudentAdded { return value(for: field) == nil ? "student" : "copied" }
    switch field {
    case .weight:
      if isHistoryWeightPrefill == true { return "inherited" }
      if prescribed.weightKg != nil { return "coach" }
      if actualWeight == nil { return "student" }
      if case .percentage = prescribed.intensity { return "calculated" }
      if isAccessory, actualWeight == previousAccessoryWeight { return "inherited" }
      return "unknown"
    case .reps: return prescribed.reps == nil ? "student" : "coach"
    case .rpe, .rir: return value(for: field) == nil ? "student" : "coach"
    }
  }
}

extension MeetPRNumberPad.Field {
  var eventField: String {
    switch self {
    case .weight: "weight"
    case .reps: "reps"
    case .rpe: "rpe"
    case .rir: "rir"
    }
  }
}

@MainActor
final class WorkoutTelemetry {
  typealias Row = TodayWorkoutSetRowDraft
  var capture: () -> StudentRecorder? = { Analytics.shared.student }
  var hasVideo: (Row) -> Bool = { _ in false }
  private var started: [UUID: Date] = [:]
  private var edits: [WorkoutKeypadCell.Address: FieldHistory] = [:]
  var methods: [UUID: String] = [:]

  private struct FieldHistory {
    let source: String
    let initial: Decimal?
    var count = 0

    func direction(_ value: Decimal?) -> String {
      switch (initial, value) {
      case (let original?, let final?):
        final == original ? "same" : final > original ? "up" : "down"
      case (nil, nil): "same"
      case (nil, _): "filled"
      case (_, nil): "cleared"
      }
    }
  }

  func begin(day: UUID, recorder: StudentRecorder) {
    guard started[day] == nil else { return }
    started[day] = Date()
    recorder.send(.workoutLogStart, ["source": .enumCase("training")])
  }

  func saved(day: UUID, rows: [Row]) {
    guard let start = started.removeValue(forKey: day), let recorder = capture() else { return }
    let count = rows.filter { !$0.needsTrainingResult && !$0.isWarmup }.count
    recorder.send(
      .workoutLogSave,
      [
        "n_sets": .int(count),
        "duration_ms": .int(max(0, Int(Date().timeIntervalSince(start) * 1000))),
      ])
  }

  @discardableResult
  func edited(
    before: Row, after: Row?, field: MeetPRNumberPad.Field, day: UUID?, operation: UUID? = nil
  ) -> Bool {
    guard let after, let day, before.id == after.id, let recorder = capture() else { return false }
    let old = before.value(for: field)
    let new = after.value(for: field)
    guard old != new else { return false }
    begin(day: day, recorder: recorder)
    let key = WorkoutKeypadCell.Address(rowID: before.id, field: field)
    var history = edits[key] ?? FieldHistory(source: before.source(for: field), initial: old)
    history.count += 1
    edits[key] = history
    var props = after.eventContext(day: day)
    props["field"] = .enumCase(field.eventField)
    props["count"] = .int(history.count)
    props["source"] = .enumCase(history.source)
    props["direction"] = .enumCase(history.direction(new))
    props["is_reverted"] = .bool(history.initial == new)
    props["is_corrected"] = .bool(wasFilled(before))
    props["operation_id"] = .id(operation ?? UUID())
    recorder.record(.fieldEdit, props)
    return true
  }

  func wasFilled(_ row: Row) -> Bool {
    row.filledBy == "hold" || methods[row.id] == "all" || methods[row.id] == "partial_all"
  }
}

extension WorkoutTelemetry {
  struct Operation {
    let id = UUID()
    let day: UUID
    let recorder: StudentRecorder
    let method: String
  }

  func operation(_ method: String, day: UUID?) -> Operation? {
    guard let recorder = capture(), let day else { return nil }
    if method != "backfill" { begin(day: day, recorder: recorder) }
    return Operation(day: day, recorder: recorder, method: method)
  }

  func finish(_ operation: Operation?, affected: Int) {
    guard let operation else { return }
    operation.recorder.record(
      .completion,
      [
        "operation_id": .id(operation.id), "plan_day_id": .id(operation.day),
        "method": .enumCase(operation.method), "affected": .int(affected),
        "offset_min": .int(TimeZone.current.secondsFromGMT() / 60),
      ])
  }

  func result(_ row: Row, operation: Operation?, outcome: String) {
    guard let operation else { return }
    let prior = methods[row.id]
    let corrected = wasFilled(row) && operation.method == "single"
    let stored = row.filledBy == "silent" ? "silent" : row.filledBy == "hold" ? "unknown" : nil
    let original = prior ?? stored ?? operation.method
    methods[row.id] = original
    var props = row.eventContext(day: operation.day)
    props["operation_id"] = .id(operation.id)
    props["method"] = .enumCase(original)
    props["is_corrected"] = .bool(corrected)
    props["outcome"] = .enumCase(outcome)
    operation.recorder.record(.setResult, props)
  }

  func backfilled(_ row: Row, log: StudentSetLog, operation: Operation?) {
    guard let operation else { return }
    var saved = row
    saved.loggedSetID = log.id
    result(saved, operation: operation, outcome: log.failed ? "failed" : "completed")
    logged(saved, completed: log.completed, failed: log.failed, recorder: operation.recorder)
  }

  func logged(_ row: Row, completed: Bool, failed: Bool, recorder: StudentRecorder?) {
    guard let recorder, row.prescribed.setIndex >= 0, completed || failed,
      row.needsTrainingResult || row.failed != failed
    else { return }
    recorder.send(
      .setLogged,
      [
        "exercise_id": .id(row.exerciseID), "set_index": .int(row.prescribed.setIndex),
        "has_video": .bool(hasVideo(row)), "outcome": .enumCase(failed ? "failed" : "completed"),
      ])
  }
}

extension TodayWorkoutViewModel {
  func noteVisit(_ draft: TodayWorkoutSetRowDraft) -> MessageVisit? {
    guard let recorder = telemetry.capture(), let day = currentDay else { return nil }
    var props = draft.eventContext(day: day.id)
    let started = currentDrafts?.contains { !$0.needsTrainingResult || $0.hasSavedRecord } == true
    props["phase"] = .enumCase(day.completedAt != nil ? "after" : started ? "during" : "before")
    return MessageVisit(kind: "note", recorder: recorder, context: props)
  }
}

/// Shared across training view lifetimes, reset on process launch.
@MainActor
final class ReviewTelemetry {
  enum Entry: String, Sendable { case reward, dock }
  enum Stage: String, Sendable { case shown, open }
  private struct Impression: Hashable {
    let student: UUID
    let day: UUID
    let entry: Entry
  }

  static let shared = ReviewTelemetry { Analytics.shared.deliveryRecorder(for: $0)?.1 }
  private let capture: (UUID) -> StudentRecorder?
  private var shown = Set<Impression>()

  init(capture: @escaping (UUID) -> StudentRecorder?) {
    self.capture = capture
  }

  func record(_ stage: Stage, entry: Entry, day: UUID, student: UUID) {
    guard let recorder = capture(student) else { return }
    if stage == .shown {
      guard shown.insert(Impression(student: student, day: day, entry: entry)).inserted
      else { return }
    }
    recorder.record(
      .review,
      [
        "stage": .enumCase(stage), "entry": .enumCase(entry), "plan_day_id": .id(day),
      ])
  }
}

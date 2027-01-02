import Analytics
import Foundation
import Testing

@testable import StudentKit

final class EventSample: @unchecked Sendable {
  private let lock = NSLock()
  private var events: [(AnalyticsEvent, StudentProperties)] = []
  var recorder: StudentRecorder {
    StudentRecorder { [self] name, props in lock.withLock { events.append((name, props)) } }
  }

  func props(_ action: String) -> [StudentProperties] {
    lock.withLock { events.map(\.1).filter { $0["action"] == .enumCase(action) } }
  }

  func count(_ name: AnalyticsEvent) -> Int {
    lock.withLock { events.filter { $0.0 == name }.count }
  }
}

@MainActor
@Test func keypadEndsOneEditAndFillCountsOnlyChangedRows() async throws {
  let plan = StudentAddedTestPlan.unsettledDemo()
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(
      store: TestStudentPlanStore(seed: [StudentDemoSeed.studentID: plan])),
    logs: InMemoryStudentTrainingLogRepository())
  let sample = EventSample()
  model.telemetry.capture = { sample.recorder }
  await model.load(dayID: plan.days[0].id, studentID: StudentDemoSeed.studentID)
  let group = try #require(model.allDaySheet.first)
  let row = try #require(group.rows.first)
  let pad = WorkoutKeypadSession()
  #expect(sample.count(.workoutLogStart) == 0)
  pad.openAllDay(draft: row, viewModel: model, field: .weight)
  pad.update("1")
  pad.update("138")
  #expect(sample.props("field_edit").isEmpty)
  pad.fillAllDay(.downward, viewModel: model)
  pad.fillAllDay(.downward, viewModel: model)
  pad.dismiss()
  #expect(sample.props("fill").map { $0["affected"] } == [.int(group.rows.count - 1), .int(0)])
  let manual = sample.props("field_edit").filter { $0["set_id"] == .id(row.prescribed.id) }
  let fillID = try #require(sample.props("fill").first?["operation_id"])
  let batched = sample.props("field_edit").filter { $0["operation_id"] == fillID }
  #expect(batched.count == group.rows.count - 1)
  #expect(manual.first?["operation_id"] != fillID)
  #expect(manual.count == 1)
  #expect(manual.first?["count"] == .int(1))
  #expect(sample.count(.workoutLogStart) == 1)
  #expect(sample.count(.setLogged) == 0)
}

@MainActor
@Test func singleThenExerciseReportsOnlyNewResultsAndKeepsOriginalMethod() async throws {
  let plan = StudentAddedTestPlan.unsettledDemo()
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(
      store: TestStudentPlanStore(seed: [StudentDemoSeed.studentID: plan])),
    logs: InMemoryStudentTrainingLogRepository())
  let sample = EventSample()
  model.telemetry.capture = { sample.recorder }
  await model.load(dayID: plan.days[0].id, studentID: StudentDemoSeed.studentID)
  let group = try #require(model.allDaySheet.first)
  let row = try #require(group.rows.first)
  await model.cycleSetResult(id: row.id)
  #expect(sample.count(.setLogged) == 1)
  #expect(await model.toggleAllDayExercise(group.id))
  let results = sample.props("set_result")
  #expect(results.count == group.rows.count)
  #expect(results.first?["method"] == .enumCase("single"))
  #expect(
    sample.props("completion").map { $0["affected"] } == [.int(1), .int(group.rows.count - 1)])
  #expect(sample.count(.workoutLogStart) == 1)
}

@Test func trimCountsOnlyEffectiveGesturesAgainstSystemSelection() {
  let events = EventSample()
  let session = VideoTrimSession(
    sourceURL: URL.temporaryDirectory.appending(path: UUID().uuidString),
    maxDurationSeconds: 90, source: .camera, recorder: events.recorder, onSave: { _ in },
    onCancel: {}, onFailure: {})
  var range = VideoTrimSelection(sourceDurationSeconds: 180, maxDurationSeconds: 90)
  session.measure?.prepare(range)
  session.measure?.end(.start, selection: range)
  range.moveEnd(to: 150)
  session.measure?.end(.end, selection: range)
  range.moveStart(to: 0)
  session.measure?.end(.start, selection: range)
  session.cancelled()
  session.failed()
  let result = events.props("trim")
  #expect(result.count == 1)
  #expect(result.first?["count"] == .int(2))
  #expect(result.first?["edge"] == .enumCase("both"))
  #expect(result.first?["is_reverted"] == .bool(true))
  #expect(result.first?["removed"] == .enumCase("none"))
}

@Test func cameraVisitStartsOnceAndPreservesLensAfterFailedSwitch() throws {
  let events = EventSample()
  let capture = try #require(CameraVisit(recorder: events.recorder, context: [:]))
  capture.prepare()
  capture.ready(front: false)
  capture.flipped(front: true)
  capture.record("flip_failed")
  capture.record("start")
  let result = events.props("camera")
  #expect(
    result.compactMap { $0["stage"] }
      == ["open", "ready", "flip", "flip_failed", "start"].map(AnalyticsValue.enumCase))
  #expect(result.last?["lens"] == .enumCase("front"))
  #expect(result.first?["operation_id"] == result.last?["operation_id"])
  #expect(result.last?["offset_min"] != nil)
  #expect(result.last?["duration_ms"] != nil)
}

@Test func uploadConfirmationCountsExportFailureAndKeepsIntendedTarget() {
  let events = EventSample()
  let owner = UUID()
  let id = UUID()
  let send = VideoSubmission(
    studentID: UUID(),
    target: .init(
      setID: id, planExerciseID: UUID(), planDayID: nil, exerciseID: nil, index: 1, logID: nil),
    observer: { _ in (owner, events.recorder) })
  let session = VideoTrimSession(
    sourceURL: URL.temporaryDirectory.appending(path: UUID().uuidString),
    maxDurationSeconds: VideoUploadConfiguration.default.maxDurationSeconds, submission: send,
    onSave: { _ in }, onCancel: {}, onFailure: {})
  session.confirmUpload()
  session.confirmUpload()
  session.failed()
  let signals = events.props("delivery")
  #expect(signals.map { $0["stage"] } == [.enumCase("confirm"), .enumCase("failed")])
  #expect(signals.first?["send_id"] == signals.last?["send_id"])
  #expect(signals.first?["set_id"] == .id(id))
  #expect(signals.first?["set_index"] == .int(1))
}

@MainActor
@Test func videoBeforeStudentAddedLogUsesRealDayAndExercise() async throws {
  let plan = StudentAddedTestPlan.unsettledDemo()
  let model = TodayWorkoutViewModel(
    plans: InMemoryStudentPlanRepository(
      store: TestStudentPlanStore(seed: [StudentDemoSeed.studentID: plan])),
    logs: InMemoryStudentTrainingLogRepository())
  await model.load(dayID: plan.days[0].id, studentID: StudentDemoSeed.studentID)
  var row = try #require(model.allDaySheet.first?.rows.first)
  row.studentAddedDayID = plan.days[0].id
  row.loggedSetID = nil
  let events = EventSample()
  let submission = VideoSubmission(
    studentID: UUID(), target: row.submissionTarget, observer: { _ in (UUID(), events.recorder) })
  submission.confirm()
  let signal = try #require(events.props("delivery").first)
  #expect(signal["plan_day_id"] == .id(plan.days[0].id))
  #expect(signal["exercise_id"] == .id(row.exerciseID))
  #expect(signal["set_index"] == .int(row.prescribed.setIndex))
  #expect(signal["set_id"] == nil)
  #expect(signal["plan_exercise_id"] == nil)
}

@MainActor
@Test func reviewShownIsOncePerEntryDayAndAccountOnlyWithConsent() {
  let sample = EventSample()
  let day = UUID()
  let student = UUID()
  var consent = false
  let review = ReviewTelemetry { _ in consent ? sample.recorder : nil }
  review.record(.shown, entry: .reward, day: day, student: student)
  review.record(.open, entry: .reward, day: day, student: student)
  #expect(sample.count(.studentAction) == 0)
  consent = true
  for entry in [ReviewTelemetry.Entry.reward, .dock] {
    for _ in 0..<2 { review.record(.shown, entry: entry, day: day, student: student) }
    review.record(.open, entry: entry, day: day, student: student)
  }
  let events = sample.props("review")
  #expect(
    events.map { $0["stage"] } == [
      .enumCase("shown"), .enumCase("open"),
      .enumCase("shown"), .enumCase("open"),
    ])
  #expect(
    events.map { $0["entry"] } == [
      .enumCase("reward"), .enumCase("reward"),
      .enumCase("dock"), .enumCase("dock"),
    ])
  #expect(events.allSatisfy { $0["plan_day_id"] == .id(day) })
  review.record(.shown, entry: .reward, day: UUID(), student: student)
  review.record(.shown, entry: .reward, day: day, student: UUID())
  #expect(sample.count(.studentAction) == 6)
}

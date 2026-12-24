import Foundation
import Testing
import ViewInspector

@testable import StudentKit

@MainActor
@Suite struct WorkoutCompletionFlowModelTests {
  @Test func untouchedCelebrationFinishesAfterFiveSeconds() async {
    var finished = 0
    let model = WorkoutCompletionFlowModel(initialPhase: .celebration)
    await model.autoClose(
      sleep: { duration in
        #expect(duration == .seconds(5))
        #expect(finished == 0)
      },
      onFinish: { finished += 1 }
    )
    #expect(finished == 1)
  }

  @Test func touchingCelebrationCancelsAutocloseButAllowsManualFinish() async {
    var finished = 0
    let model = WorkoutCompletionFlowModel(initialPhase: .celebration)
    await model.autoClose(
      sleep: { _ in model.touch() },
      onFinish: { finished += 1 }
    )
    #expect(finished == 0)
    #expect(!model.isAutoClosePending)
    model.finish { finished += 1 }
    #expect(finished == 1)
  }

  @Test func openingReportBeforeDeadlineKeepsItOpen() async {
    var finished = 0
    let model = WorkoutCompletionFlowModel(initialPhase: .celebration)
    await model.autoClose(
      sleep: { _ in model.openReview() },
      onFinish: { finished += 1 }
    )
    #expect(model.phase == .review)
    #expect(finished == 0)
  }

  @Test func bannerReviewDoesNotStartTimer() async {
    let model = WorkoutCompletionFlowModel(initialPhase: .review)
    await model.autoClose(
      sleep: { _ in Issue.record("Review must not schedule autoclose") },
      onFinish: { Issue.record("Review must remain open") }
    )
  }

  @Test func manualFinishDuringWaitIsNotRepeatedAtDeadline() async {
    var finished = 0
    let model = WorkoutCompletionFlowModel(initialPhase: .celebration)
    await model.autoClose(
      sleep: { _ in model.finish { finished += 1 } },
      onFinish: { finished += 1 }
    )
    #expect(finished == 1)
  }

  @Test func cancelledSleepDoesNotCloseFlow() async {
    let model = WorkoutCompletionFlowModel(initialPhase: .celebration)
    await model.autoClose(
      sleep: { _ in throw CancellationError() },
      onFinish: { Issue.record("Cancelled flow must not finish") }
    )
    #expect(!model.didFinish)
  }

}

extension WorkoutCompletionFlowModelTests {
  @Test(arguments: ["regular", "reduced", "dismissed", "cancelled"])
  func rewardAppearanceDoesNotImplyReviewButtonWasShown(mode: String) async throws {
    let day = StudentAddedTestPlan.unsettledDemo().days[0]
    let sample = EventSample()
    var flow = WorkoutCompletionFlowView(
      presentation: WorkoutCompletionPresentation(
        day: day, drafts: [], references: [:], weekCode: "W1D1", coachName: nil),
      studentID: UUID(), dayID: day.id, onFinish: {})
    flow.reviewTelemetry = ReviewTelemetry { _ in sample.recorder }
    let reward = try flow.inspect().find(WorkoutCelebrationView.self)
    do {
      try reward.callOnAppear()
    } catch InspectionError.modifierNotFound {
      // The reward page may have no appearance callback.
    }
    #expect(sample.props("review").isEmpty)
    let celebration = try reward.actualView()
    var waited = false
    await celebration.reviewFade.reveal(reduceMotion: mode == "reduced") { delay in
      waited = true
      #expect(delay == .milliseconds(820))
      #expect(sample.props("review").isEmpty)
      if mode == "dismissed" { celebration.onFinish() }
      if mode == "cancelled" { throw CancellationError() }
    }
    #expect(waited == (mode != "reduced"))
    let events = sample.props("review")
    if mode == "dismissed" || mode == "cancelled" {
      #expect(events.isEmpty)
    } else {
      #expect(events.map { $0["entry"] } == [.enumCase("reward")])
      #expect(events.map { $0["stage"] } == [.enumCase("shown")])
    }
  }
}

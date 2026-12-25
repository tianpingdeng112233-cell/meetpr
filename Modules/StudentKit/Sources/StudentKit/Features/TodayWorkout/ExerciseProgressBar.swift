import DesignSystem
import SwiftUI

struct ExerciseProgressBar: View {
  let node: AllDayExercise.Node
  let progress: TrainingSetProgress
  var backfill = false

  var fraction: CGFloat {
    if node == .completed && (backfill || progress.total == 0) { return 1 }
    return progress.fraction
  }
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Capsule()
      .fill(node == .current ? Color.MeetPR.exerciseTrack : Color.MeetPR.textGhost)
      .frame(width: MeetPRSpacing.space1)
      .overlay {
        GeometryReader { proxy in
          Capsule()
            .fill(
              LinearGradient(
                colors: node == .completed && fraction == 1
                  ? [.MeetPR.success] : [.MeetPR.exerciseStart, .MeetPR.exerciseEnd],
                startPoint: .top, endPoint: .bottom)
            )
            .frame(height: proxy.size.height * fraction)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: fraction)
        }
      }
      .accessibilityHidden(true)
  }
}

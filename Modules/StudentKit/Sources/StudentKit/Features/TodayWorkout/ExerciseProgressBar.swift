import DesignSystem
import SwiftUI

struct ExerciseProgressBar: View {
  let node: AllDayExercise.Node
  let progress: TrainingSetProgress
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let fraction: CGFloat = node == .completed ? 1 : progress.fraction
    Capsule()
      .fill(node == .current ? Color.MeetPR.exerciseTrack : Color.MeetPR.textGhost)
      .frame(width: MeetPRSpacing.space1)
      .overlay {
        GeometryReader { proxy in
          Capsule()
            .fill(
              LinearGradient(
                colors: node == .completed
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

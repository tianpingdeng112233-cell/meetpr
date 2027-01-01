import DesignSystem
import SwiftUI

struct UpdateVideoDemo: View {
  let progress: Double

  private var repetitions: Double {
    if progress < 0.3 { return progress * 5 }
    return 1.5 + max(0, progress - 0.42) / 0.58 * 4.5
  }

  private var clock: String {
    let seconds =
      progress < 0.3
      ? 117 + progress / 0.3 * 3.99
      : 120 + 86 * updateEase(progress, 0.42, 0.9)
    return Duration.seconds(Int(seconds)).formatted(
      .time(pattern: .minuteSecond(padMinuteToLength: 2)))
  }

  var body: some View {
    let hold = updateEase(progress, 0.27, 0.3) - updateEase(progress, 0.42, 0.46)
    let visible = 1 - updateEase(progress, 0.47, 0.54)
    let strike = updateEase(progress, 0.34, 0.41)
    ZStack {
      VideoDemoScene(depth: (1 - cos(2 * .pi * repetitions)) / 2)
      VStack(spacing: 0) {
        VStack(spacing: 6 * visible) {
          Text(clock)
            .font(.MeetPR.mono(size: MeetPRFontMetrics.size54, weight: .bold))
            .foregroundStyle(hold > 0.5 ? Color.MeetPR.gold300 : Color.MeetPR.inkOnCTAFill)
          Text(StudentStrings.replacing(.cameraRecorderComponents001, values: ["02:00"]))
            .font(.MeetPR.body(size: MeetPRFontMetrics.size24, weight: .semibold))
            .foregroundStyle(Color.MeetPR.inkOnCTAFill.opacity(0.87))
            .fixedSize()
            .overlay {
              Capsule().fill(Color.MeetPR.danger)
                .frame(height: 4).padding(.horizontal, -6)
                .scaleEffect(x: strike, anchor: .leading)
            }
            .frame(height: 36 * visible)
            .opacity(visible)
            .clipped()
        }
        .padding(.horizontal, 26).padding(.vertical, 12)
        .background(SpeedPalette.dim, in: .rect(cornerRadius: MeetPRRadius.modal))
        .scaleEffect(1 + 0.07 * max(0, 1 - abs(progress - 0.45) / 0.05))
        Spacer()
        Circle().strokeBorder(Color.MeetPR.inkOnCTAFill, lineWidth: 5)
          .frame(width: 82, height: 82)
          .overlay {
            RoundedRectangle(cornerRadius: MeetPRRadius.inset)
              .fill(Color.MeetPR.danger).frame(width: 34, height: 34)
          }
      }
      .padding(.top, 26).padding(.bottom, 10)
    }
  }
}

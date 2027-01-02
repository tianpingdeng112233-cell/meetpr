import DesignSystem
import SwiftUI

struct FailureCapsule: View {
  var compact = false
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    Text(StudentStrings.localized(.loadTypeFailure))
      .font(.MeetPR.body(size: compact ? 10 : 11, weight: .semibold))
      .foregroundStyle(Color.MeetPR.goldText)
      .lineLimit(1).minimumScaleFactor(0.7)
      .padding(.horizontal, compact ? 5 : 6)
      .frame(minHeight: compact ? 15 : 18)
      .background(Color.MeetPR.goldRGB.opacity(scheme == .dark ? 0.18 : 0.14), in: .capsule)
      .accessibilityHidden(true)
  }
}

struct FailureRepsValue: View {
  let count: Int?
  let recorded: Bool
  let current: Bool
  var animated = true
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    let width: CGFloat = size.isAccessibilitySize ? 56 : 24
    HStack(spacing: 3) {
      Text("×").font(.MeetPR.body(size: 12)).foregroundStyle(Color.MeetPR.textSecondary)
      if let count {
        Text(String(count)).frame(width: width)
      } else {
        RoundedRectangle(cornerRadius: 7)
          .fill(Color.MeetPR.surfaceCard)
          .frame(width: width, height: size.isAccessibilitySize ? 48 : 28)
          .overlay {
            RoundedRectangle(cornerRadius: 7).strokeBorder(
              recorded ? Color.MeetPR.textMuted.opacity(0.55) : Color.MeetPR.gold500,
              lineWidth: 1.5)
          }
          .background {
            if current {
              RoundedRectangle(cornerRadius: 9).fill(Color.MeetPR.goldRGB.opacity(0.18)).padding(-2)
            }
          }
          .overlay { if current { FailureCaret(animated: animated) } }
      }
      FailureCapsule()
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Self.spoken(count))
  }

  static func spoken(_ count: Int?) -> String {
    count.map { StudentStrings.replacing(.failureCount, values: [String($0)]) }
      ?? StudentStrings.localized(.failurePending)
  }
}

struct FailureCaret: View {
  var animated = true
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    TimelineView(.animation(minimumInterval: 0.55, paused: reduceMotion || !animated)) { tick in
      let phase = tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.1)
      Capsule().fill(Color.MeetPR.gold500).frame(width: 2, height: 15)
        .opacity(reduceMotion || !animated || phase < 0.55 ? 1 : 0)
    }
  }
}

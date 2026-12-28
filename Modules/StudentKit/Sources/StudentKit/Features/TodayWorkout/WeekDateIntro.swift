import DesignSystem
import SwiftUI

struct WeekDateIntro: View {
  let onDismiss: () -> Void

  var body: some View {
    ZStack {
      Color.MeetPR.surfaceFocus.opacity(0.42).ignoresSafeArea()
      VStack(spacing: MeetPRSpacing.space5) {
        WeekDateDemonstration().accessibilityHidden(true)
        VStack(spacing: MeetPRSpacing.point6) {
          Text(StudentStrings.localized(.dateCalendarTitle))
            .font(.headline)
            .foregroundStyle(Color.MeetPR.textPrimary)
          Text(StudentStrings.localized(.dateCalendarDetail))
            .font(.subheadline)
            .lineSpacing(3)
            .foregroundStyle(Color.MeetPR.textSecondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        Button(action: onDismiss) {
          Text(StudentStrings.localized(.weekDatesOk))
            .font(.body.bold())
            .foregroundStyle(Color.MeetPR.ctaText)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Color.MeetPR.ctaBackground, in: .capsule)
        }
        .buttonStyle(PressScaleButtonStyle())
      }
      .padding(MeetPRSpacing.space5)
      .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 24))
      .frame(maxWidth: 340)
      .padding(.horizontal, MeetPRSpacing.point28)
      .accessibilityAddTraits(.isModal)
    }
  }
}

private struct WeekDateDemonstration: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var start = Date.now

  var body: some View {
    TimelineView(.animation(minimumInterval: 1 / 24, paused: reduceMotion)) { tick in
      let phase =
        reduceMotion ? 2.5 : tick.date.timeIntervalSince(start).truncatingRemainder(dividingBy: 3.4)
      let expanded = phase >= 1
      let picked = phase >= 2
      let pressing = phase >= 0.55 && !expanded
      VStack(spacing: MeetPRSpacing.space2) {
        ForEach(0..<(expanded ? 2 : 1), id: \.self) { row in
          HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { index in
              let number = 14 + row * 7 + index
              let highlighted = number == (picked ? 24 : 16)
              Text(String(number))
                .font(.MeetPR.mono(size: MeetPRFontMetrics.size13, weight: .semibold))
                .foregroundStyle(highlighted ? Color.MeetPR.gold900 : Color.MeetPR.textSecondary)
                .frame(width: 28, height: 28)
                .background(highlighted ? Color.MeetPR.gold200 : .clear, in: .circle)
                .overlay {
                  if highlighted { Circle().stroke(Color.MeetPR.gold500, lineWidth: 1.5) }
                }
                .scaleEffect(highlighted && pressing ? 1.15 : 1)
                .overlay {
                  if (pressing && number == 16) || (phase >= 1.7 && number == 24 && !reduceMotion) {
                    Image(systemName: "hand.point.up.left.fill")
                      .font(.title2)
                      .symbolRenderingMode(.palette)
                      .foregroundStyle(Color.MeetPR.textPrimary, Color.MeetPR.surfaceCard)
                      .offset(x: 10, y: 17)
                  }
                }
                .frame(maxWidth: .infinity)
            }
          }
        }
      }
      .padding(MeetPRSpacing.space2)
      .background(expanded ? Color.MeetPR.surfaceCard : Color.clear, in: .rect(cornerRadius: 12))
      .frame(height: 112)
      .padding(.horizontal, MeetPRSpacing.space2)
      .background(Color.MeetPR.bgBase, in: .rect(cornerRadius: 16))
      .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
  }
}

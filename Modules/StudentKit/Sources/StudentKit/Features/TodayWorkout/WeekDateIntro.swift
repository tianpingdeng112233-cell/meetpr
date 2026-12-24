import DesignSystem
import SwiftUI

struct WeekDateIntro: View {
  let onDismiss: () -> Void

  var body: some View {
    ZStack {
      Color.black.opacity(0.42).ignoresSafeArea()
      VStack(spacing: MeetPRSpacing.space5) {
        WeekDateDemonstration().accessibilityHidden(true)
        VStack(spacing: MeetPRSpacing.point6) {
          Text(StudentStrings.localized(.weekDatesTitle))
            .font(.headline)
            .foregroundStyle(Color.MeetPR.textPrimary)
          Text(StudentStrings.localized(.weekDatesDetail))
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
  @Environment(\.locale) private var locale
  @State private var start = Date.now

  var body: some View {
    TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { tick in
      let phase = tick.date.timeIntervalSince(start).truncatingRemainder(dividingBy: 3) / 3
      let fraction = phase < 0.92 ? (phase - 0.22) / 0.36 : (1 - phase) / 0.08
      let travel = reduceMotion ? 0.5 : (1 - cos(.pi * min(1, max(0, fraction)))) / 2
      HStack(spacing: 0) {
        ForEach(22...26, id: \.self) { number in
          VStack(spacing: MeetPRSpacing.space3) {
            let date = PlanCalendarDayIdentity.utcCalendar.date(
              from: DateComponents(year: 2026, month: 12, day: number))
            Text(date.map { WeekDateText.weekday($0, locale: locale) } ?? "")
              .font(.caption2)
            Text(number == 23 || number == 24 ? "" : String(number))
              .font(.MeetPR.mono(size: MeetPRFontMetrics.size15))
              .frame(width: 33, height: 33)
              .foregroundStyle(number == 25 ? Color.MeetPR.gold900 : Color.MeetPR.textMuted)
              .background(number == 25 ? Color.MeetPR.gold200 : .clear, in: .circle)
          }
          .frame(maxWidth: .infinity)
        }
      }
      .foregroundStyle(Color.MeetPR.textMuted)
      .overlay {
        GeometryReader { proxy in
          WeekDateDisc(number: travel > 0.8 ? 24 : 23)
            .frame(width: 41, height: 41)
            .overlay {
              Image(systemName: "hand.point.up.left.fill")
                .font(.title)
                .symbolRenderingMode(.palette)
                .foregroundStyle(Color.MeetPR.textPrimary, Color.MeetPR.surfaceCard)
                .offset(x: 14, y: 22)
            }
            .position(x: proxy.size.width * (1.5 + travel) / 5, y: proxy.size.height - 16.5)
        }
      }
    }
    .padding(.horizontal, 10)
    .padding(.top, 16)
    .padding(.bottom, 24)
    .background(Color.MeetPR.bgBase, in: .rect(cornerRadius: 16))
  }
}

struct WeekDateDisc: View {
  let number: Int

  var body: some View {
    Text(String(number))
      .font(.MeetPR.mono(size: MeetPRFontMetrics.size15, weight: .bold))
      .foregroundStyle(Color.MeetPR.gold900)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color.MeetPR.gold200, in: .circle)
      .overlay { Circle().stroke(Color.MeetPR.gold500, lineWidth: 2) }
  }
}

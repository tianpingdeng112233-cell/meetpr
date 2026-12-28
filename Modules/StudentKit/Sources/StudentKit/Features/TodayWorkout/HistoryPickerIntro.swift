import DesignSystem
import SwiftUI

struct HistoryPickerIntro: View {
  let onDismiss: () -> Void

  var body: some View {
    ZStack {
      Color.black.opacity(0.42).ignoresSafeArea()
      ViewThatFits(in: .vertical) {
        HistoryPickerCard(onDismiss: onDismiss).fixedSize(horizontal: false, vertical: true)
        ScrollView { HistoryPickerCard(onDismiss: onDismiss) }
      }
      .frame(maxWidth: 334)
      .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 24))
      .padding(.horizontal, 28).padding(.vertical, 12)
      .accessibilityAddTraits(.isModal)
    }
  }

}

private struct HistoryPickerCard: View {
  let onDismiss: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var start = Date.now

  var body: some View {
    VStack(spacing: 0) {
      Text(StudentStrings.localized(.historyIntro)).font(.headline).padding(.bottom, 16)
      TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { tick in
        let phase =
          reduceMotion
          ? 0.8 : tick.date.timeIntervalSince(start).truncatingRemainder(dividingBy: 4) / 4
        VStack(spacing: 0) {
          HistoryZoomDemo(phase: phase).accessibilityHidden(true)
          caption(.historyZoom)
          HistorySelectionDemo(phase: phase).accessibilityHidden(true)
          caption(.historyBatch)
        }
      }
      Button(action: onDismiss) {
        Text(StudentStrings.localized(.weekDatesOk))
          .font(.body.bold()).foregroundStyle(Color.MeetPR.ctaText)
          .frame(maxWidth: .infinity, minHeight: 50)
          .background(Color.MeetPR.ctaBackground, in: .capsule)
      }.buttonStyle(PressScaleButtonStyle())
    }
    .foregroundStyle(Color.MeetPR.textPrimary).multilineTextAlignment(.center)
    .padding(20).padding(.top, 2)
  }

  private func caption(_ key: StudentStrings.Key) -> some View {
    Text(StudentStrings.localized(key)).font(.subheadline)
      .foregroundStyle(Color.MeetPR.textSecondary)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, 10).padding(.bottom, 18)
  }
}

private struct HistoryZoomDemo: View {
  let phase: Double
  let exercises: [[StudentStrings.Key]] = [
    [.calendarSquat, .historyLegPress], [.calendarBench, .historyPressdown],
    [.calendarDeadlift, .historyRow],
  ]

  private func ease(_ start: Double, _ end: Double) -> Double {
    let value = max(0, min(1, (phase - start) / (end - start)))
    return (1 - cos(.pi * value)) / 2
  }

  var body: some View {
    let zoom = ease(0.24, 0.42) - ease(0.86, 1)
    let spread = ease(0.2, 0.42)
    HStack(alignment: .top, spacing: 3) {
      ForEach(0..<5, id: \.self) { column in
        let index = column / 2
        VStack(spacing: 3) {
          Text(String(21 + column)).font(.MeetPR.body(size: 15, weight: .semibold))
            .frame(height: 28)
          if column.isMultiple(of: 2) {
            Text(verbatim: "W4D\(index + 1)").font(.MeetPR.body(size: 11, weight: .semibold))
              .frame(maxWidth: .infinity, minHeight: 20)
              .foregroundStyle(Color.MeetPR.workoutLabelText)
              .background(Color.MeetPR.workoutLabel, in: .rect(cornerRadius: 6))
            ForEach(0..<2, id: \.self) { row in
              Text(StudentStrings.localized(exercises[index][row]))
                .font(.MeetPR.body(size: 11, weight: .medium))
                .frame(maxWidth: .infinity, minHeight: 18)
                .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 5))
                .opacity(zoom).offset(y: -8 * (1 - zoom))
            }
          }
        }.frame(maxWidth: .infinity)
      }
    }
    .lineLimit(1).minimumScaleFactor(0.65)
    .padding(.horizontal, 8).frame(height: 122)
    .background(Color.MeetPR.bgBase)
    .overlay {
      ForEach([-1.0, 1.0], id: \.self) { direction in
        Circle().fill(Color.MeetPR.textPrimary.opacity(0.2))
          .overlay { Circle().strokeBorder(Color.MeetPR.surfaceCard, lineWidth: 2) }
          .frame(width: 24, height: 24)
          .offset(x: direction * (10 + 32 * spread), y: 13 - direction * (8 + 30 * spread))
          .opacity(ease(0.12, 0.20) - ease(0.42, 0.52))
      }
    }
    .clipShape(.rect(cornerRadius: 16))
  }
}

private struct HistorySelectionDemo: View {
  let phase: Double

  var body: some View {
    let second = phase >= 0.4 && phase < 0.94
    VStack(spacing: 8) {
      VStack(spacing: 0) {
        ForEach(0..<2, id: \.self) { index in
          let checked = index == 0 || second
          HStack {
            Text(StudentStrings.localized(index == 0 ? .historyRaise : .historyExtension))
              .font(.MeetPR.body(size: 14.5, weight: .semibold)).tracking(0.4)
            Spacer()
            Image(systemName: "checkmark").font(.caption.bold())
              .foregroundStyle(checked ? Color.white : .clear)
              .frame(width: 22, height: 22)
              .background(checked ? Color.MeetPR.gold500 : .clear, in: .circle)
              .overlay { Circle().strokeBorder(checked ? Color.clear : Color.MeetPR.borderStrong) }
              .scaleEffect(index == 1 ? 1 + 0.2 * max(0, 1 - abs(phase - 0.4) / 0.06) : 1)
          }.padding(.horizontal, 12).frame(minHeight: 38)
          if index == 0 { Divider() }
        }
      }.background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 10))
      Text(StudentStrings.replacing(.pickerAdd, values: [second ? "2" : "1"]))
        .font(.MeetPR.body(size: 13, weight: .semibold))
        .frame(maxWidth: .infinity, minHeight: 34).pickerCapsule()
    }.padding(10).background(Color.MeetPR.bgBase, in: .rect(cornerRadius: 16))
  }
}

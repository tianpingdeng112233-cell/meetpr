import CoreModels
import DesignSystem
import SwiftUI

struct SelfTotalCard: View {
  let data: SelfTrendData
  let open: () -> Void
  var body: some View {
    let current = data.current(nil)
    let baseline = data.value(nil, on: SelfClock.offset(data.today, by: -28))
    VStack(alignment: .leading, spacing: 0) {
      SelfFlexibleRow(spacing: 0) {
        HStack(spacing: 0) {
          Button(action: open) {
            Text(selfText("home.total")).font(.MeetPR.body(size: 14.5, weight: .medium))
          }
          SelfHelpButton(topic: .e1rm)
        }
        Spacer(minLength: 0)
        if let current, let baseline, current > baseline {
          Button(action: open) {
            HStack(spacing: 4) {
              Text(selfText("home.last4w"))
              Text("+" + SelfTrendKind.e1rm.number(current - baseline)).bold().foregroundStyle(
                Color.MeetPR.success)
            }.font(.footnote).padding(.horizontal, 12).padding(.vertical, 5)
              .overlay { Capsule().stroke(Color.MeetPR.borderDefault) }
          }
        }
      }.padding(.horizontal, 18).padding(.top, 10).foregroundStyle(Color.MeetPR.textSecondary)
      Button(action: open) {
        VStack(alignment: .leading, spacing: 4) {
          if let current {
            SelfKilograms(value: SelfTrendKind.e1rm.number(current), size: 44).padding(
              .horizontal, 18)
            let series = data.series(nil, after: SelfClock.offset(data.today, by: -84))
            if series.count > 1, let last = series.last {
              SelfCurveView(plot: SelfPlot(series, today: last.day), mini: true)
                .frame(height: 78).padding(.horizontal, 8).padding(.top, 10)
            } else {
              Color.clear.frame(height: 16)
            }
          } else {
            SelfGhost().frame(height: 96).padding(.horizontal, 18).padding(.top, 6)
            SelfFlexibleRow(spacing: 18) {
              ForEach(LiftFamily.allCases, id: \.self) { lift in
                let checked = data.current(lift) != nil
                Label {
                  Text(lift.selfLabel).font(.subheadline.bold())
                } icon: {
                  Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(checked ? Color.MeetPR.success : Color.MeetPR.borderStrong)
                }
              }
            }.padding(.horizontal, 18).padding(.bottom, 18)
          }
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
      }
    }.background {
      Button(action: open) { Color.clear.contentShape(.rect) }.accessibilityHidden(true)
    }.selfPanel().buttonStyle(.plain)
  }
}

struct SelfKilograms: View {
  let value: String
  let size: CGFloat
  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 5) {
      Text(value).font(.MeetPR.mono(size: size, weight: .bold)).tracking(-size * 0.038)
        .lineLimit(1).minimumScaleFactor(0.45)
      Text("kg").font(.MeetPR.body(size: 18, weight: .medium)).foregroundStyle(
        Color.MeetPR.textMuted)
    }
  }
}

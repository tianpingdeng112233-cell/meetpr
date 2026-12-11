import DesignSystem
import SwiftUI

struct StudentCoachHeader<Trailing: View>: View {
  let coachName: String
  let isExample: Bool
  let trailing: Trailing

  init(
    coachName: String, isExample: Bool = false,
    @ViewBuilder trailing: () -> Trailing = { EmptyView() }
  ) {
    self.coachName = coachName
    self.isExample = isExample
    self.trailing = trailing()
  }

  var body: some View {
    HStack(spacing: MeetPRSpacing.space3) {
      Text(String(coachName.prefix(1)))
        .font(.title3.bold())
        .frame(width: 40, height: 40)
        .background(
          LinearGradient(
            colors: [Color.MeetPR.goldGradientStart, Color.MeetPR.gold400],
            startPoint: .topLeading, endPoint: .bottomTrailing), in: .circle
        )
        .opacity(isExample ? 0.5 : 1)
      Text(coachName)
        .font(.MeetPR.body(size: MeetPRFontMetrics.size22, weight: .bold))
        .opacity(isExample ? 0.5 : 1)

      Spacer()
      if isExample { ExampleBadge() }
      trailing
    }
    .padding(.horizontal, MeetPRSpacing.point18)
    .padding(.top, MeetPRSpacing.space1)
    .padding(.bottom, MeetPRSpacing.point14)
    .overlay(alignment: .bottom) {
      Rectangle()
        .fill(Color.MeetPR.borderHairline)
        .frame(height: 1)
    }
  }
}

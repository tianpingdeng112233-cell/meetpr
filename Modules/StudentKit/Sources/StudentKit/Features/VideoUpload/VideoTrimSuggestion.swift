#if os(iOS)
  import DesignSystem
  import SwiftUI

  struct VideoTrimSuggestion: View {
    let dismiss: () -> Void

    var body: some View {
      ZStack {
        Color.MeetPR.completedVideoCloseFill.accessibilityHidden(true)
        ViewThatFits(in: .vertical) {
          card().fixedSize(horizontal: false, vertical: true)
          // Keep both actions visible in the video area at the approved large size.
          card().dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .fixedSize(horizontal: false, vertical: true)
          ScrollView {
            card()
          }
          .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: 318)
        .padding(.horizontal, MeetPRSpacing.space3)
      }
      .clipped()
    }

    private func card() -> some View {
      VStack(spacing: MeetPRSpacing.point14) {
        Text(StudentStrings.localized(.trimSuggestionTitle))
          .font(.MeetPR.body(size: MeetPRFontMetrics.size18, weight: .bold))
          .foregroundStyle(Color.MeetPR.textPrimary)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityAddTraits(.isHeader)
        TrimIllustration()
          .accessibilityHidden(true)
          .allowsHitTesting(false)
          .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        HStack(spacing: MeetPRSpacing.point10) {
          Button {
            RecorderTrimSuggestionPreference.disablePermanently()
            dismiss()
          } label: {
            label(StudentStrings.localized(.trimSuggestionNever), primary: false)
              .overlay {
                Capsule().strokeBorder(Color.MeetPR.borderStrong, lineWidth: 1.5)
              }
          }
          Button(action: dismiss) {
            label(StudentStrings.acknowledge, primary: true)
              .background(Color.MeetPR.ctaBackground, in: .capsule)
          }
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, MeetPRSpacing.point18)
      .padding(.top, MeetPRSpacing.point18)
      .padding(.bottom, MeetPRSpacing.space4)
      .background {
        RoundedRectangle(cornerRadius: MeetPRRadius.modal)
          .fill(Color.MeetPR.surfaceCard)
          .shadow(color: Color.MeetPR.modalShadow, radius: 22, y: 18)
      }
    }

    private func label(_ text: String, primary: Bool) -> some View {
      Text(text)
        .font(.MeetPR.body(size: MeetPRFontMetrics.size16, weight: primary ? .bold : .semibold))
        .foregroundStyle(primary ? Color.MeetPR.ctaText : Color.MeetPR.textPrimary)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, MeetPRSpacing.space2)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.point48)
        .contentShape(.capsule)
    }
  }

  private struct TrimIllustration: View {
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var start = Date.now

    var body: some View {
      if calm {
        TrimExample(progress: 0.66)
      } else {
        TimelineView(.animation(minimumInterval: 1 / 30)) { tick in
          let elapsed = max(0, tick.date.timeIntervalSince(start))
          TrimExample(progress: elapsed.truncatingRemainder(dividingBy: 5.2) / 5.2)
        }
      }
    }
  }

  private struct TrimExample: View {
    let progress: Double

    var body: some View {
      let reset = updateEase(progress, 0.94, 1)
      let start = 0.3 * (updateEase(progress, 0.14, 0.36) - reset)
      let end = 1 - 0.2 * (updateEase(progress, 0.44, 0.64) - reset)
      let duration = Duration.seconds(Int((72 * (end - start)).rounded()))
      VStack(spacing: MeetPRSpacing.space3) {
        TrimExampleFrames()
          .padding(.horizontal, 11)
          .frame(height: 72)
          .overlay {
            GeometryReader { proxy in
              let width = proxy.size.width - 22
              let left = width * start
              let right = width * end
              ZStack(alignment: .leading) {
                SpeedPalette.dim.frame(width: left).offset(x: 11)
                SpeedPalette.dim.frame(width: width - right).offset(x: 11 + right)
                RoundedRectangle(cornerRadius: MeetPRRadius.inset)
                  .strokeBorder(Color.MeetPR.gold500, lineWidth: 3)
                  .frame(width: right - left + 6).offset(x: 8 + left)
                handle(touch: updateEase(progress, 0.06, 0.12) - updateEase(progress, 0.38, 0.42))
                  .offset(x: left)
                handle(touch: updateEase(progress, 0.38, 0.43) - updateEase(progress, 0.68, 0.72))
                  .offset(x: right)
              }
            }
          }
        HStack(spacing: MeetPRSpacing.space3) {
          Text(verbatim: "1:12").strikethrough().foregroundStyle(Color.MeetPR.textDisabled)
          Image(systemName: "arrow.right").font(.MeetPR.body(size: MeetPRFontMetrics.size20))
            .foregroundStyle(Color.MeetPR.textTertiary)
          Text(duration.formatted(.time(pattern: .minuteSecond)))
            .bold().foregroundStyle(Color.MeetPR.goldText)
        }
        .font(.MeetPR.mono(size: MeetPRFontMetrics.size26, weight: .medium))
        .lineLimit(1).minimumScaleFactor(0.6)
      }
    }

    private func handle(touch: Double) -> some View {
      RoundedRectangle(cornerRadius: MeetPRRadius.inset)
        .fill(Color.MeetPR.gold500).frame(width: 22)
        .overlay {
          Capsule().fill(Color.MeetPR.inkOnCTAFill.opacity(0.8)).frame(width: 2.5, height: 26)
          Circle().fill(Color.MeetPR.inkOnCTAFill.opacity(0.55))
            .overlay { Circle().strokeBorder(Color.MeetPR.inkOnCTAFill, lineWidth: 2) }
            .frame(width: 30, height: 30).offset(y: 16).opacity(touch)
        }
    }
  }

  private struct TrimExampleFrames: View {
    var body: some View {
      HStack(spacing: 0) {
        ForEach([-120, -95, -60], id: \.self) { offset in
          VideoDemoScene(depth: 0, waitingOffset: Double(offset))
        }
        ForEach(0..<5) { index in
          VideoDemoScene(depth: [0, 1, 0.2, 1, 0][index])
        }
        VideoDemoScene(depth: 0, waitingOffset: 70)
        VideoDemoScene(depth: 0, waitingOffset: 120)
      }
      .clipShape(.rect(cornerRadius: MeetPRRadius.inset))
    }
  }
#endif

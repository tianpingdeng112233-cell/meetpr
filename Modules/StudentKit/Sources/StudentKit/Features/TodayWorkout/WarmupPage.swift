import DesignSystem
import SwiftUI

/// Only the warmup-specific tints come from the prototype.
private enum WarmupColors {
  static let background = pair(0xF9EFE6, 0x231A10)
  static let border = pair(0xE0C9B5, 0x4A3820)
  static let title = pair(0x54290F, 0xFFE3BC)
  static let flame = pair(0xBE8258, 0xF5A623)
  static let arrow = pair(0x944A1C, 0xF5A623)
  static let badge = pair(0xF1DFD1, 0x3A2A14)
  static let number = pair(0x8A4A17, 0xFFD98A)
  static let doneBackground = pair(0xE9F3ED, 0x14211A)
  static let doneBorder = pair(0xB5D5C1, 0x2F4A39)
  static let doneTitle = pair(0x14532D, 0xBFE3CC)
  static let doneBadge = pair(0xD5E8DC, 0x1F3428)
  static let doneNumber = pair(0x166534, 0x9BD0AF)

  private static func pair(_ light: Int, _ dark: Int) -> Color {
    func color(_ value: Int) -> Color {
      Color(
        red: Double(value >> 16) / 255, green: Double((value >> 8) & 255) / 255,
        blue: Double(value & 255) / 255)
    }
    return Color(light: color(light), dark: color(dark))
  }
}

struct WarmupEntry: View {
  let presentation: WarmupPresentation
  let animateCompletion: Bool
  let consumeFeedback: () -> Void
  let open: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var starting = false

  var body: some View {
    let done = presentation.done && !starting
    Button(action: open) {
      HStack(spacing: MeetPRSpacing.point9) {
        Image(systemName: presentation.done ? "checkmark.circle.fill" : "flame")
          .font(.MeetPR.system(size: MeetPRFontMetrics.size20, weight: .semibold))
          .foregroundStyle(presentation.done ? Color.MeetPR.success : WarmupColors.flame)
          .scaleEffect(starting ? 0.3 : 1)
          .animation(
            reduceMotion || starting ? nil : .spring(duration: 0.42, bounce: 0.35),
            value: starting)
        Text(presentation.title)
          .font(.MeetPR.body(size: MeetPRFontMetrics.size17, weight: .bold))
          .foregroundStyle(done ? WarmupColors.doneTitle : WarmupColors.title)
          .fixedSize(horizontal: false, vertical: true)
        Text(presentation.count)
          .font(.MeetPR.body(size: MeetPRFontMetrics.size13, weight: .semibold))
          .fixedSize(horizontal: false, vertical: true)
          .foregroundStyle(done ? WarmupColors.doneNumber : WarmupColors.number)
          .padding(.horizontal, MeetPRSpacing.space2)
          .frame(minHeight: MeetPRSpacing.point22)
          .background(done ? WarmupColors.doneBadge : WarmupColors.badge, in: .capsule)
        Spacer(minLength: 0)
        Image(systemName: "chevron.right")
          .font(.MeetPR.system(size: MeetPRFontMetrics.size13, weight: .semibold))
          .foregroundStyle(done ? Color.MeetPR.success : WarmupColors.arrow)
      }
      .padding(.horizontal, MeetPRSpacing.point18)
      .padding(.vertical, MeetPRSpacing.space2)
      .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.point52)
      .background(done ? WarmupColors.doneBackground : WarmupColors.background, in: .capsule)
      .overlay {
        Capsule().strokeBorder(done ? WarmupColors.doneBorder : WarmupColors.border)
      }
      .shadow(color: WarmupColors.title.opacity(done ? 0 : 0.09), radius: 3, y: 2)
      .contentShape(.capsule)
    }
    .buttonStyle(PressScaleButtonStyle())
    .accessibilityLabel(presentation.spoken)
    .accessibilityIdentifier("training.warmup")
    .task(id: animateCompletion) {
      guard animateCompletion else { return }
      if presentation.done, !reduceMotion {
        starting = true
        await Task.yield()
        withAnimation(.easeOut(duration: 0.45)) { starting = false }
      }
      consumeFeedback()
    }
  }
}

struct WarmupPage: View {
  let presentation: WarmupPresentation
  let finish: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: MeetPRSpacing.space2) {
          Text(presentation.title)
            .font(.MeetPR.body(size: MeetPRFontMetrics.size32, weight: .bold))
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, MeetPRSpacing.space1)
          Text(presentation.intro)
            .font(.MeetPR.body(size: MeetPRFontMetrics.size15))
            .lineSpacing(MeetPRSpacing.space1)
            .foregroundStyle(Color.MeetPR.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, MeetPRSpacing.space1)
          ForEach(presentation.rows) { row in
            if let heading = row.heading, !heading.isEmpty {
              Text(heading)
                .font(.MeetPR.body(size: MeetPRFontMetrics.size14, weight: .semibold))
                .foregroundStyle(Color.MeetPR.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, MeetPRSpacing.space4)
                .padding(.horizontal, MeetPRSpacing.space1)
                .accessibilityAddTraits(.isHeader)
            }
            WarmupCard(row: row)
          }
        }
        .padding(.horizontal, MeetPRSpacing.compactPageHorizontal)
        .padding(.bottom, MeetPRSpacing.space6)
      }
      .scrollIndicators(.hidden)
      WarmupFooter(presentation: presentation, finish: finish)
    }
    .foregroundStyle(Color.MeetPR.textPrimary)
    .background(Color.MeetPR.bgBase.ignoresSafeArea())
    #if os(iOS)
      .toolbar(.visible, for: .navigationBar)
      .navigationBarTitleDisplayMode(.inline)
      .toolbarBackground(.hidden, for: .navigationBar)
    #endif
  }
}

private struct WarmupCard: View {
  let row: WarmupPresentation.Row
  @Environment(\.colorScheme) private var scheme
  @ScaledMetric(relativeTo: .footnote) private var diameter = MeetPRSpacing.point30

  var body: some View {
    HStack(spacing: MeetPRSpacing.point14) {
      Text(String(row.number))
        .font(.MeetPR.mono(size: MeetPRFontMetrics.size13, weight: .semibold))
        .foregroundStyle(WarmupColors.number)
        .frame(width: diameter, height: diameter)
        .minimumScaleFactor(0.6)
        .lineLimit(1)
        .background(WarmupColors.badge, in: .circle)
      VStack(alignment: .leading, spacing: MeetPRSpacing.point3) {
        Text(row.name)
          .font(.MeetPR.body(size: MeetPRFontMetrics.size17, weight: .semibold))
        if !row.detail.isEmpty {
          Text(row.detail)
            .font(.MeetPR.body(size: MeetPRFontMetrics.size14))
            .foregroundStyle(Color.MeetPR.textSecondary)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.vertical, MeetPRSpacing.point11)
    .padding(.horizontal, MeetPRSpacing.point14)
    .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
    .background {
      RoundedRectangle(cornerRadius: MeetPRRadius.point14)
        .fill(Color.MeetPR.surfaceCard)
        .shadow(color: scheme == .dark ? .clear : Color.MeetPR.cardShadow, radius: 3, y: 2)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(row.spoken)
  }
}

private struct WarmupFooter: View {
  let presentation: WarmupPresentation
  let finish: () -> Void

  var body: some View {
    Group {
      if presentation.done {
        Label(presentation.finishTitle, systemImage: "checkmark.circle.fill")
          .font(.MeetPR.body(size: MeetPRFontMetrics.size16, weight: .semibold))
          .foregroundStyle(WarmupColors.doneTitle)
          .padding(.horizontal, MeetPRSpacing.point18)
          .padding(.vertical, MeetPRSpacing.space2)
          .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.point52)
          .background(Color.MeetPR.successTint, in: .capsule)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(presentation.finishTitle)
          .accessibilityIdentifier("warmup.done")
      } else {
        FinishTrainingButton(action: finish, title: presentation.finishTitle)
          .accessibilityIdentifier("warmup.finish")
      }
    }
    .padding(.horizontal, MeetPRSpacing.pageHorizontal)
    .padding(.vertical, MeetPRSpacing.space3)
    .overlay(alignment: .top) {
      Rectangle().fill(Color.MeetPR.borderSubtle).frame(height: MeetPRSpacing.point1)
    }
  }
}

import DesignSystem
import SwiftUI

/// Floating ring geometry: 16pt edge margin, 12pt gap to the header and the completion button.
enum RestRingMetrics {
  static let diameter: CGFloat = 76
  static let edgeInset: CGFloat = 16 + diameter / 2
  static let verticalInset: CGFloat = 12 + diameter / 2
}

enum RestRingTouch: Sendable {
  case idle, pressed, dragging

  func moving(by offset: CGSize) -> Self {
    if self == .dragging || hypot(offset.width, offset.height) > 8 { return .dragging }
    return .pressed
  }
}

struct RestRingFloatingButton: View {
  let remaining: Int
  let total: Int
  let running: Bool
  let done: Bool
  let headerBottom: CGFloat
  let dockTop: CGFloat?
  @Binding var globalFrame: CGRect
  let onTap: () -> Void
  @AppStorage("meetpr.restRing.left") private var left = false
  @AppStorage("meetpr.restRing.verticalFraction") private var verticalFraction = 1.0
  @State private var translation: CGSize = .zero
  @State private var touch = RestRingTouch.idle

  private var accessibilityName: StudentStrings.Key {
    if running { return .restRingTimer }
    return done ? .restRingDone : .restRingSettings
  }

  var body: some View {
    GeometryReader { proxy in
      let origin = proxy.frame(in: .global).minY
      let inset = RestRingMetrics.verticalInset
      let lower = max(inset, headerBottom - origin + inset)
      // The completion dock includes space3 padding above its actual button.
      let buttonTop = dockTop.map { $0 + MeetPRSpacing.space3 } ?? (origin + proxy.size.height)
      let upper = max(
        lower, min(proxy.size.height, buttonTop - origin) - inset)
      let centerY = lower + (upper - lower) * min(1, max(0, verticalFraction))
      let centerX = left ? RestRingMetrics.edgeInset : proxy.size.width - RestRingMetrics.edgeInset
      Button(action: onTap) {
        RestRingButtonFace(remaining: remaining, total: total, running: running, done: done)
      }
      .buttonStyle(.plain)
      .scaleEffect(touch == .pressed ? 1.06 : 1)
      .accessibilityLabel(StudentStrings.localized(accessibilityName))
      .accessibilityValue(RestRingTime.text(remaining))
      .accessibilityIdentifier("restRing.button")
      .onGeometryChange(for: CGRect.self) {
        $0.frame(in: .global)
      } action: { frame in
        globalFrame = frame
      }
      .position(x: centerX + translation.width, y: centerY + translation.height)
      .highPriorityGesture(
        DragGesture(minimumDistance: 0)
          .onChanged { value in
            touch = touch.moving(by: value.translation)
            if touch == .dragging {
              translation = CGSize(
                width: min(
                  proxy.size.width - RestRingMetrics.edgeInset,
                  max(RestRingMetrics.edgeInset, centerX + value.translation.width))
                  - centerX,
                height: min(upper, max(lower, centerY + value.translation.height)) - centerY)
            }
          }
          .onEnded { value in
            if touch.moving(by: value.translation) == .dragging {
              left = centerX + value.translation.width < proxy.size.width / 2
              if upper > lower {
                verticalFraction = min(
                  1, max(0, (centerY + translation.height - lower) / (upper - lower)))
              }
            } else {
              onTap()
            }
            resetTouch()
          }
      )
    }
    .onDisappear { resetTouch() }
  }

  private func resetTouch() {
    touch = .idle
    translation = .zero
  }
}

private struct RestRingButtonFace: View {
  let remaining: Int
  let total: Int
  let running: Bool
  let done: Bool

  var body: some View {
    ZStack {
      Circle().fill(Color.MeetPR.surface3)
      if running {
        RestRingProgress(remaining: remaining, total: total, width: 5)
        Text(RestRingTime.text(remaining))
          .font(.system(size: 20, weight: .bold, design: .monospaced))
          .foregroundStyle(remaining <= 10 ? Color.MeetPR.gold500 : Color.MeetPR.textPrimary)
      } else if done {
        Circle().strokeBorder(Color.MeetPR.gold500, lineWidth: 5)
        Text(StudentStrings.localized(.restRingDone))
          .font(.system(size: 15, weight: .bold))
          .multilineTextAlignment(.center)
          .foregroundStyle(Color.MeetPR.textPrimary)
      } else {
        Circle().strokeBorder(Color.MeetPR.gold500, lineWidth: 1.5)
        VStack(spacing: 3) {
          Image(systemName: "timer").font(.system(size: 24)).foregroundStyle(Color.MeetPR.gold500)
          Text(RestRingTime.text(remaining))
            .font(.system(size: 14, weight: .bold, design: .monospaced))
            .foregroundStyle(Color.MeetPR.textPrimary)
        }
      }
    }
    .frame(width: RestRingMetrics.diameter, height: RestRingMetrics.diameter)
    .contentShape(.circle)
  }
}

struct RestRingHeaderBottomKey: PreferenceKey {
  static let defaultValue: CGFloat = 0
  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
    value = max(value, nextValue())
  }
}

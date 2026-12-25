import DesignSystem
import SwiftUI

struct RestRingFirstCue: Sendable {
  let ring: CGRect
  let label: CGRect
  let offset: CGFloat

  /// Both incoming frames are global. The scrim and disk use the cover's local coordinates.
  init?(
    presentation: RestRingSession.Presentation?, screen: CGRect, safeArea: EdgeInsets,
    diameter: CGFloat, ring: CGRect, labelSize: CGSize
  ) {
    guard presentation == .firstSettings, !ring.isEmpty, labelSize.width > 0,
      labelSize.height > 0
    else { return nil }
    let local = ring.offsetBy(dx: -screen.minX, dy: -screen.minY)
    let x = local.midX < screen.width / 2 ? local.maxX + 20 : local.minX - 20 - labelSize.width
    let label = CGRect(
      origin: CGPoint(x: x, y: local.midY - labelSize.height / 2), size: labelSize)
    guard
      let offset = Self.diskOffset(
        screen: screen.size, safeArea: safeArea, diameter: diameter, ring: local, label: label)
    else { return nil }
    self.ring = local
    self.label = label
    self.offset = offset
  }

  static func diskOffset(
    screen: CGSize, safeArea: EdgeInsets, diameter: CGFloat, ring: CGRect, label: CGRect
  ) -> CGFloat? {
    let bounds = CGRect(
      x: safeArea.leading, y: safeArea.top,
      width: screen.width - safeArea.leading - safeArea.trailing,
      height: screen.height - safeArea.top - safeArea.bottom)
    let center = CGPoint(x: screen.width / 2, y: screen.height / 2)
    let radius = diameter / 2
    guard bounds.contains(ring), bounds.contains(label),
      center.x - radius >= bounds.minX, center.x + radius <= bounds.maxX
    else { return nil }

    // At the rectangle's nearest x, the circle needs only this much vertical clearance.
    var above = center.y
    var below = center.y
    let distance = radius + 12
    for rect in [ring, label] {
      let horizontal = max(0, rect.minX - center.x, center.x - rect.maxX)
      guard horizontal < distance else { continue }
      let vertical = sqrt(distance * distance - horizontal * horizontal)
      above = min(above, rect.minY - vertical)
      below = max(below, rect.maxY + vertical)
    }
    let upward = (above - center.y).rounded(.down)
    let downward = (below - center.y).rounded(.up)
    let candidates = ring.midY < center.y ? [downward, upward] : [upward, downward]
    return candidates.first { offset in
      center.y + offset - radius >= bounds.minY && center.y + offset + radius <= bounds.maxY
    }
  }
}

struct RestRingSettingsDisk: View {
  @Binding var mainSeconds: Int
  @Binding var accessorySeconds: Int
  @Binding var vibration: Bool
  @Binding var sound: Bool

  var body: some View {
    VStack(spacing: 16) {
      Text(StudentStrings.localized(.restRingSettings))
        .font(.system(size: 14, weight: .bold))
        .foregroundStyle(Color.MeetPR.textSecondary)
      HStack(spacing: 16) {
        RestRingDurationWheel(title: .restRingMain, seconds: $mainSeconds)
        RestRingDurationWheel(title: .restRingAccessory, seconds: $accessorySeconds)
      }
      HStack(spacing: 40) {
        RestRingAlertToggle(
          title: .restRingVibration, icon: "iphone.radiowaves.left.and.right",
          enabled: $vibration)
        RestRingAlertToggle(title: .restRingSound, icon: "speaker.wave.2", enabled: $sound)
      }
    }
    .frame(width: 340, height: 340)
    .background(Color.MeetPR.surface2, in: .circle)
    .overlay { Circle().strokeBorder(Color.MeetPR.borderStrong, lineWidth: 1) }
    .accessibilityIdentifier("restRing.settings")
  }
}

private struct RestRingDurationWheel: View {
  let title: StudentStrings.Key
  @Binding var seconds: Int

  var body: some View {
    VStack(spacing: 4) {
      Text(StudentStrings.localized(title))
        .font(.system(size: 13))
        .foregroundStyle(Color.MeetPR.textSecondary)
      Picker(StudentStrings.localized(title), selection: $seconds) {
        ForEach(Array(stride(from: 30, through: 600, by: 15)), id: \.self) { value in
          Text(Duration.seconds(value).formatted(.time(pattern: .minuteSecond)))
            .font(.system(size: 22, weight: .bold, design: .monospaced))
            .tag(value)
        }
      }
      #if os(iOS)
        .pickerStyle(.wheel)
      #endif
      .frame(width: 112, height: 102)
      .clipped()
    }
  }
}

private struct RestRingAlertToggle: View {
  let title: StudentStrings.Key
  let icon: String
  @Binding var enabled: Bool

  var body: some View {
    VStack(spacing: 6) {
      Button {
        enabled.toggle()
      } label: {
        Image(systemName: icon)
          .font(.system(size: 20))
          .foregroundStyle(enabled ? Color.MeetPR.inkOnGold : Color.MeetPR.textSecondary)
          .frame(width: 48, height: 48)
          .background(enabled ? Color.MeetPR.gold500 : Color.MeetPR.surface3, in: .circle)
          .overlay {
            if !enabled { Circle().strokeBorder(Color.MeetPR.borderStrong, lineWidth: 1) }
          }
      }
      .buttonStyle(.plain)
      .accessibilityLabel(StudentStrings.localized(title))
      .accessibilityValue(StudentStrings.localized(enabled ? .restRingOn : .restRingOff))
      let status = StudentStrings.localized(enabled ? .restRingOn : .restRingOff)
      Text("\(StudentStrings.localized(title)) · \(status)")
        .font(.system(size: 11))
        .foregroundStyle(Color.MeetPR.textSecondary)
    }
  }
}

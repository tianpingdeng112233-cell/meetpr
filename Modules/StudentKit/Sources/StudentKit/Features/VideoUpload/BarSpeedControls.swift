import SwiftUI

enum SpeedCopy: String {
  case measure, result, guide, side, steady, whole, skip, okay, plate, standard, other, start
  case busy, cancel, failed, done, speed, reps, rep, rpe, more, detail, save, saved, back
  case frame, larger, smaller, resize, saving, saveFailed, albumFailed, speedUnit
  case diameterUnit, weightUnit

  var text: String {
    String(
      localized: String.LocalizationValue(stringLiteral: "student.vbt." + rawValue),
      bundle: .module)
  }
}

enum SpeedPalette {
  static let gold = Color(red: 1, green: 184 / 255, blue: 0)
  static let ink = Color(red: 17 / 255, green: 24 / 255, blue: 39 / 255)
  static let dim = Color(red: 0.047, green: 0.047, blue: 0.055).opacity(0.62)
}

struct SpeedButton: ButtonStyle {
  enum Kind { case primary, secondary, light }
  let kind: Kind
  var wide = false
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(wide ? .body.bold() : .subheadline.bold())
      .lineLimit(1).minimumScaleFactor(0.72)
      .padding(.horizontal, 14)
      .frame(maxWidth: wide ? .infinity : nil, minHeight: wide ? 52 : 40)
      .foregroundStyle(foreground)
      .background(fill, in: .capsule)
      .overlay { Capsule().stroke(border, lineWidth: kind == .light ? 1.5 : 1) }
      .frame(minHeight: 44)
      .contentShape(.rect)
      .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.5)
  }

  private var foreground: Color {
    switch kind {
    case .primary: SpeedPalette.ink
    case .secondary: Color(red: 1, green: 203 / 255, blue: 69 / 255)
    case .light: Color(red: 154 / 255, green: 74 / 255, blue: 6 / 255)
    }
  }

  private var fill: Color {
    switch kind {
    case .primary: SpeedPalette.gold
    case .secondary: SpeedPalette.dim
    case .light: Color(red: 1, green: 246 / 255, blue: 220 / 255)
    }
  }

  private var border: Color {
    switch kind {
    case .primary: .clear
    case .secondary: SpeedPalette.gold.opacity(0.6)
    case .light: Color(red: 233 / 255, green: 180 / 255, blue: 92 / 255)
    }
  }
}

struct SpeedIcon: View {
  let symbol: String
  let label: SpeedCopy
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: symbol).font(.body.bold()).foregroundStyle(.white)
        .frame(width: 44, height: 44)
        .background(SpeedPalette.dim, in: .circle)
        .overlay { Circle().stroke(.white.opacity(0.2)) }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label.text)
  }
}

struct SpeedEntry: View {
  let measured: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Label((measured ? SpeedCopy.result : .measure).text, systemImage: "arrow.up.circle")
    }
    .buttonStyle(SpeedButton(kind: .primary))
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    .accessibilityIdentifier("vbt.entry")
  }
}

struct SpeedDetailButton: View {
  let filled: Bool
  let ended: Bool
  let action: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var pulse = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        Text((filled ? SpeedCopy.more : .rpe).text)
        Image(systemName: "chevron.right").imageScale(.small)
      }
    }
    .buttonStyle(SpeedButton(kind: .secondary))
    .opacity(pulse ? 0.65 : 1)
    .onChange(of: ended && !filled && !reduceMotion, initial: true) { _, active in
      withAnimation(active ? .easeInOut(duration: 0.6).repeatForever() : nil) {
        pulse = active
      }
    }
  }
}

struct BarSpeedSaveControl: View {
  @Binding var saved: Bool
  @Binding var saving: Bool

  var body: some View {
    Button {
      guard !saving, !saved else { return }
      saving = true
    } label: {
      // Keep the scrubber and time labels stationary while the spinner is visible.
      Label(
        (saved ? SpeedCopy.saved : .save).text,
        systemImage: saved ? "checkmark" : "arrow.down.to.line"
      )
      .opacity(saving ? 0 : 1)
      .overlay {
        if saving { ProgressView().tint(.white) }
      }
    }
    .buttonStyle(SpeedButton(kind: .secondary))
    .fixedSize(horizontal: true, vertical: false)
    .disabled(saved || saving)
    .accessibilityLabel((saving ? SpeedCopy.saving : saved ? .saved : .save).text)
    .accessibilityIdentifier("vbt.save")
  }
}

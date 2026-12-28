import CoreModels
import DesignSystem
import SwiftUI

// The login palette is private to AppShell. Keep the meet variants local.
private enum MeetColors {
  static let button = Color(light: rgb(227, 181, 124), dark: rgb(138, 90, 34))
  static let ink = Color(light: rgb(74, 46, 12), dark: rgb(255, 244, 230))
  static let disabledButton = Color(light: rgb(239, 217, 189), dark: rgb(74, 48, 24))
  static let disabledInk = Color(light: rgb(160, 134, 103), dark: rgb(143, 116, 88))
  static let selected = Color(light: rgb(255, 241, 210), dark: rgb(64, 46, 21))
  static let selectedInk = Color(light: rgb(124, 58, 5), dark: rgb(255, 224, 173))

  private static func rgb(_ red: Double, _ green: Double, _ blue: Double) -> Color {
    Color(red: red / 255, green: green / 255, blue: blue / 255)
  }
}

struct MeetPrimaryStyle: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  var keypad = false
  var secondary = false

  func makeBody(configuration: Configuration) -> some View {
    let ink = enabled ? MeetColors.ink : MeetColors.disabledInk
    configuration.label
      .foregroundStyle(secondary ? Color.MeetPR.textPrimary : ink)
      .background {
        let fill = enabled ? MeetColors.button : MeetColors.disabledButton
        if keypad {
          RoundedRectangle(cornerRadius: 18).fill(fill)
        } else {
          Capsule().fill(secondary ? Color.MeetPR.surfaceCard : fill)
        }
      }
      .opacity(configuration.isPressed ? 0.82 : 1)
  }
}

struct MeetChoice: View {
  let title: String
  let isSelected: Bool
  var font: Font = .subheadline
  var height: CGFloat = 44
  var compact = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(title)
        .font(isSelected ? font.bold() : font.weight(.semibold))
        .multilineTextAlignment(.center)
        .padding(.horizontal, compact ? 12 : 4)
        .frame(minWidth: 44, maxWidth: compact ? nil : .infinity, minHeight: height)
        .foregroundStyle(isSelected ? MeetColors.selectedInk : Color.MeetPR.textPrimary)
        .background(isSelected ? MeetColors.selected : Color.MeetPR.surfaceCard, in: .capsule)
        .overlay {
          Capsule().strokeBorder(
            isSelected ? Color.MeetPR.gold500 : Color.MeetPR.borderSubtle,
            lineWidth: isSelected ? 1.5 : 1)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

struct MeetSegments<Value: Equatable>: View {
  @Binding var selection: Value
  let first: (String, Value)
  let second: (String, Value)

  var body: some View {
    HStack(spacing: 0) {
      MeetChoice(
        title: first.0, isSelected: selection == first.1, font: .footnote,
        height: 32, compact: true
      ) { if selection != first.1 { selection = first.1 } }
      MeetChoice(
        title: second.0, isSelected: selection == second.1, font: .footnote,
        height: 32, compact: true
      ) { if selection != second.1 { selection = second.1 } }
    }
    .padding(.horizontal, 3)
    .background { Capsule().fill(Color.MeetPR.surfaceKey).padding(.vertical, 3) }
  }
}

struct MeetEventPicker: View {
  @Binding var event: MeetEvent
  @ScaledMetric(relativeTo: .headline) private var mainSize: CGFloat = 19
  @ScaledMetric(relativeTo: .headline) private var mainHeight: CGFloat = 58
  @ScaledMetric(relativeTo: .subheadline) private var singleHeight: CGFloat = 46

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(meetText(.event)).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
      GeometryReader { bounds in
        HStack(spacing: 10) {
          MeetChoice(
            title: meetText(.threeLift), isSelected: event == .threeLift,
            font: .system(size: mainSize, weight: .heavy), height: mainHeight
          ) {
            event = .threeLift
          }
          .frame(width: max(0, bounds.size.width - 10) * 1.35 / 2.35)
          MeetChoice(
            title: meetText(.singleLift), isSelected: event != .threeLift,
            height: singleHeight
          ) {
            if event == .threeLift { event = .bench }
          }
        }
      }.frame(height: mainHeight)
      if event != .threeLift {
        HStack(spacing: 10) {
          MeetChoice(title: meetText(.benchOnly), isSelected: event == .bench) { event = .bench }
          MeetChoice(title: meetText(.deadliftOnly), isSelected: event == .deadlift) {
            event = .deadlift
          }
        }
      }
    }
  }
}

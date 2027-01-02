import SwiftUI

struct MeetPRAllDayNumberPad: View {
  let field: MeetPRNumberPad.Field
  let initialInput: NumberPadTextInput
  let context: String
  let actions: MeetPRAllDayPadActions
  let onChange: (String) -> Void
  @State private var feedback = 0

  private var currentInput: NumberPadTextInput {
    actions.editedInput ?? initialInput
  }

  var body: some View {
    VStack(spacing: MeetPRSpacing.space3) {
      HStack(alignment: .firstTextBaseline, spacing: MeetPRSpacing.zero) {
        Text(actions.effortField == .rir ? "RIR" : "RPE")
          .font(.MeetPR.body(size: MeetPRFontMetrics.size14, weight: .semibold))
          .foregroundStyle(Color.MeetPR.textPrimary)
          .fixedSize()
        Spacer(minLength: MeetPRSpacing.space4)
        Text(actions.exerciseName)
          .truncationMode(.tail)
          .frame(minWidth: MeetPRSpacing.space4, alignment: .trailing)
        Text(" · " + context)
          .layoutPriority(1)
          .minimumScaleFactor(0.75)
      }
      .lineLimit(1)
      .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
      .foregroundStyle(Color.MeetPR.textSecondary)
      MeetPRNumberPadQuickPicks(
        field: actions.effortField,
        selected: field == actions.effortField ? currentInput.text : actions.effortText()
      ) { value in
        if field == actions.effortField {
          change(NumberPadTextInput(value: value, field: field))
        } else {
          actions.onPickEffort(value)
          feedback += 1
        }
      }
      HStack(spacing: MeetPRSpacing.space2) {
        MeetPRDigitGrid(field: field) { character in
          var value = currentInput
          value.append(character)
          change(value)
        } onDelete: {
          var value = currentInput
          value.deleteLast()
          change(value)
        }
        .frame(maxWidth: .infinity)
        VStack(spacing: MeetPRSpacing.space2) {
          MeetPRNumberPadFunctionKey(
            title: DesignSystemStrings.numberPadAddSet, key: "add",
            action: actions.onAdd
          )
          .disabled(!actions.canAdd)
          .opacity(actions.canAdd ? 1 : 0.4)
          MeetPRNumberPadFunctionKey(
            title: DesignSystemStrings.numberPadFill,
            subtitle: DesignSystemStrings.numberPadUp, key: "fillUp",
            action: actions.onFillUp)
          MeetPRNumberPadFunctionKey(
            title: DesignSystemStrings.numberPadFill,
            subtitle: DesignSystemStrings.numberPadDown, key: "fillDown",
            action: actions.onFillDown)
          Button(action: actions.onDone) {
            HStack(spacing: MeetPRSpacing.space1) {
              Image(systemName: "checkmark").accessibilityHidden(true)
              Text(actions.doneTitle)
            }
            .font(.MeetPR.body(size: MeetPRFontMetrics.size14, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity)
            .frame(height: MeetPRSpacing.point52)
            .foregroundStyle(Color.MeetPR.inkOnCTAFill)
            .background(Color.MeetPR.success, in: .rect(cornerRadius: MeetPRRadius.control))
          }
          .overlay { NumberPadDemoTouch(key: "done") }
          .accessibilityIdentifier("numberPad.done")
        }
        .containerRelativeFrame(.horizontal, count: 4, spacing: MeetPRSpacing.space2)
      }
      .foregroundStyle(Color.MeetPR.textPrimary)
      .buttonStyle(PressScaleButtonStyle())
    }
    .sensoryFeedback(.selection, trigger: feedback)
  }

  private func change(_ value: NumberPadTextInput) {
    actions.editedInput = value
    onChange(value.text)
    feedback += 1
  }
}

private struct MeetPRNumberPadFunctionKey: View {
  let title: String
  var subtitle: String?
  let key: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(spacing: MeetPRSpacing.space1) {
        Text(title).font(.MeetPR.body(size: MeetPRFontMetrics.size13, weight: .semibold))
        if let subtitle {
          Text(subtitle).font(.MeetPR.body(size: MeetPRFontMetrics.size11))
            .foregroundStyle(Color.MeetPR.textSecondary)
        }
      }
      .lineLimit(1)
      .minimumScaleFactor(0.75)
      .frame(maxWidth: .infinity)
      .frame(height: MeetPRSpacing.point52)
      .foregroundStyle(Color.MeetPR.textPrimary)
      .background(Color.MeetPR.surfaceRaised, in: .rect(cornerRadius: MeetPRRadius.control))
    }
    .accessibilityIdentifier("numberPad.\(key)")
  }
}

public struct MeetPRNumberPadQuickPicks: View {
  let field: MeetPRNumberPad.Field
  let selected: String
  let onSelect: (String) -> Void

  public init(field: MeetPRNumberPad.Field, selected: String, onSelect: @escaping (String) -> Void)
  {
    self.field = field
    self.selected = selected
    self.onSelect = onSelect
  }

  public var body: some View {
    HStack(spacing: MeetPRSpacing.point3) {
      ForEach(
        field == .rir
          ? ["0", "1", "2", "3", "4", "5"]
          : ["6", "6.5", "7", "7.5", "8", "8.5", "9", "9.5", "10"], id: \.self
      ) { value in
        Button {
          onSelect(value)
        } label: {
          Text(value)
            .font(.MeetPR.mono(size: MeetPRFontMetrics.size12, weight: .semibold))
            .minimumScaleFactor(0.75)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .frame(height: MeetPRSpacing.minimumHitTarget)
            .foregroundStyle(
              Double(selected) == Double(value)
                ? Color.MeetPR.inkOnCTAFill : Color.MeetPR.textPrimary
            )
            .background(
              Double(selected) == Double(value)
                ? Color.MeetPR.gold500 : Color.MeetPR.surfaceKey,
              in: .rect(cornerRadius: MeetPRRadius.control))
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityIdentifier("numberPad.quick.\(value)")
        .accessibilityAddTraits(Double(selected) == Double(value) ? .isSelected : [])
      }
    }
  }
}

extension EnvironmentValues {
  @Entry public var numberPadDemoKey: String?
}

/// Draw inside the actual key so the demo follows layout, scaling and localization.
struct NumberPadDemoTouch: View {
  let key: String
  @Environment(\.numberPadDemoKey) private var selected

  var body: some View {
    if selected == key {
      Circle().fill(Color.MeetPR.gold500.opacity(0.35)).frame(width: 34, height: 34)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
  }
}

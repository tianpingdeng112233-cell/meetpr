import SwiftUI

/// Shared digit keys for text-entry pads. The caller owns the input and action column.
public struct MeetPRDigitGrid: View {
  let field: MeetPRNumberPad.Field
  let onDigit: (String) -> Void
  let onDelete: () -> Void

  public init(
    field: MeetPRNumberPad.Field, onDigit: @escaping (String) -> Void,
    onDelete: @escaping () -> Void
  ) {
    self.field = field
    self.onDigit = onDigit
    self.onDelete = onDelete
  }

  public var body: some View {
    Grid(horizontalSpacing: MeetPRSpacing.space2, verticalSpacing: MeetPRSpacing.space2) {
      ForEach(0..<3) { row in
        GridRow {
          ForEach(1..<4) { column in
            digit(String(row * 3 + column))
          }
        }
      }
      GridRow {
        digit(".", disabled: field == .reps || field == .rir)
        digit("0")
        Button {
          onDelete()
        } label: {
          Image(systemName: "delete.left")
            .font(.MeetPR.body(size: MeetPRFontMetrics.size19))
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(Color.MeetPR.surfaceKey, in: .rect(cornerRadius: MeetPRRadius.control))
        }
        .accessibilityLabel(DesignSystemStrings.backspace)
      }
    }
  }

  private func digit(_ character: String, disabled: Bool = false) -> some View {
    Button {
      onDigit(character)
    } label: {
      Text(character)
        .font(.MeetPR.mono(size: MeetPRFontMetrics.size21, weight: .bold))
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .background(Color.MeetPR.surfaceKey, in: .rect(cornerRadius: MeetPRRadius.control))
    }
    .disabled(disabled)
    .opacity(disabled ? 0.25 : 1)
    .overlay { NumberPadDemoTouch(key: character) }
    .accessibilityIdentifier("numberPad.digit.\(character)")
    .accessibilityLabel(character == "." ? DesignSystemStrings.decimalPoint : character)
  }

}

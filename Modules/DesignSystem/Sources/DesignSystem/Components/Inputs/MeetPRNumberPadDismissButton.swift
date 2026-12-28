import SwiftUI

public struct MeetPRNumberPadDismissButton: View {
  let action: () -> Void

  public init(action: @escaping () -> Void) { self.action = action }

  public var body: some View {
    Button(action: action) {
      Image(systemName: "keyboard.chevron.compact.down")
        .font(.MeetPR.body(size: MeetPRFontMetrics.size19))
        .foregroundStyle(Color.MeetPR.textPrimary)
        .frame(width: 48, height: MeetPRSpacing.minimumHitTarget)
        .background(Color.MeetPR.surfaceRaised, in: .rect(cornerRadius: 12))
    }
    .buttonStyle(PressScaleButtonStyle())
    .accessibilityLabel(DesignSystemStrings.numberPadDismissKeyboard)
    .accessibilityIdentifier("numberPad.dismiss")
    .padding(.trailing, MeetPRSpacing.space4)
  }
}

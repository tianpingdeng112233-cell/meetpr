import DesignSystem
import SwiftUI

/// Hosted outside the tab inset so neither the tab rail nor rest controls cover the pad.
struct WorkoutKeypadOverlay: View {
  let session: WorkoutKeypadSession
  @AccessibilityFocusState private var focusedCell: WorkoutKeypadCell.Address?

  var body: some View {
    if let cell = session.current {
      ZStack(alignment: .bottom) {
        if !session.allowsBackgroundInteraction {
          Button(action: session.dismiss) {
            Color.black.opacity(0.2).contentShape(.rect)
          }
          .buttonStyle(.plain)
          .accessibilityHidden(true)
          .accessibilityIdentifier("workout.keypad.dismiss")
          .ignoresSafeArea()
        }

        let allDay = session.allDayActions != nil
        let context = allDay ? cell.allDaySetTitle : cell.context
        MeetPRNumberPad(
          field: cell.field, text: cell.value,
          contextText: context + (session.actionMessage.map { " · " + $0 } ?? ""),
          unit: cell.unit,
          commitTitle: session.next.map {
            StudentStrings.replacing(.keypadNext, values: [$0.fieldTitle])
          },
          onTextCommit: session.commit,
          onCancel: session.dismiss,
          onTextChange: session.update, dismissTitle: StudentStrings.localized(.allDayDone),
          allDayActions: session.allDayActions, allowsEmptyReps: cell.allowsEmptyReps
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(allDay ? cell.name + " · " + context : context)
        .accessibilityAddTraits(session.allowsBackgroundInteraction ? [] : .isModal)
        .accessibilityAction(.escape) { session.dismiss() }
        .accessibilityFocused($focusedCell, equals: cell.id)
        .onAppear { focusedCell = cell.id }
        .onGeometryChange(for: CGFloat.self) {
          $0.frame(in: .global).minY
        } action: {
          session.panelTop = $0
        }
        .id(cell.id)
        .accessibilityIdentifier("workout.keypad")
      }
    }
  }
}

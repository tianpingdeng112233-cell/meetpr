import CoreModels
import DesignSystem
import SwiftUI

struct WeekDateEditing {
  let targets: [Date]
  let move: (UUID, Date) -> Void
  let setPressing: (Bool) -> Void
}

@MainActor @Observable
final class WeekDateDrag {
  nonisolated static let space = "training.week.date.drag"
  var frames: [Date: CGRect] = [:]
  var source: Date?
  var point = CGPoint.zero
  var over: Date?
  var feedback = 0
  var returning = false

  func update(_ value: DragGesture.Value, date: Date, editing: WeekDateEditing) {
    editing.setPressing(true)
    guard source != nil || hypot(value.translation.width, value.translation.height) > 6 else {
      return
    }
    if source == nil || returning {
      returning = false
      source = date
      feedback += 1
    }
    let point = value.location
    self.point = CGPoint(x: point.x, y: min(23, max(-6, point.y - 46)))
    over = editing.targets.first { target in
      frames[target]?.insetBy(dx: -MeetPRSpacing.space1 / 2, dy: -70).contains(point) == true
    }
  }

  func finish(item: TrainingSequenceDay, editing: WeekDateEditing, select: () -> Void) {
    editing.setPressing(false)
    guard source != nil, !returning else {
      select()
      return
    }
    if let over {
      clear()
      editing.move(item.id, over)
    } else if let frame = frames[item.day.date] {
      returning = true
      withAnimation(.easeOut(duration: 0.18)) {
        point = CGPoint(x: frame.midX, y: frame.maxY - 20)
      } completion: {
        if self.returning { self.clear() }
      }
    } else {
      clear()
    }
  }

  func clear() {
    returning = false
    source = nil
    over = nil
  }
}

struct WeekDateTouch: View {
  let item: TrainingSequenceDay
  let drag: WeekDateDrag
  let editing: WeekDateEditing
  let select: () -> Void
  @GestureState private var pressing = false

  var body: some View {
    Color.clear
      .contentShape(.rect)
      .accessibilityHidden(true)
      .highPriorityGesture(
        DragGesture(minimumDistance: 0, coordinateSpace: .named(WeekDateDrag.space))
          .updating($pressing) { _, active, _ in active = true }
          .onChanged { value in
            drag.update(value, date: item.day.date, editing: editing)
          }
          .onEnded { value in
            drag.update(value, date: item.day.date, editing: editing)
            drag.finish(item: item, editing: editing, select: select)
          }
      )
      .onChange(of: pressing) { _, active in
        if !active {
          editing.setPressing(false)
          if !drag.returning { drag.clear() }
        }
      }
  }
}

struct WeekDateCellInteraction: ViewModifier {
  let cell: TrainingSequenceCalendarCell
  let drag: WeekDateDrag
  let editing: WeekDateEditing?
  let select: (UUID) -> Void
  @Environment(\.locale) private var locale
  @State private var shake = 0
  @GestureState private var holding = false

  @ViewBuilder func body(content: Content) -> some View {
    if let editing {
      let measured = content.onGeometryChange(for: CGRect.self) {
        $0.frame(in: .named(WeekDateDrag.space))
      } action: { frame in
        drag.frames[cell.date] = frame
      }
      if let item = cell.trainingDay, item.state != .completed {
        measured
          .overlay {
            WeekDateTouch(item: item, drag: drag, editing: editing) { select(item.id) }
          }
          .accessibilityActions {
            ForEach(editing.targets, id: \.self) { date in
              Button(
                StudentStrings.replacing(
                  .weekDatesMove, values: [WeekDateText.label(date, locale: locale)], locale: locale
                )
              ) {
                editing.move(item.id, date)
              }
            }
          }
      } else {
        measured
          .contentShape(.rect)
          .simultaneousGesture(
            DragGesture(minimumDistance: 0)
              .updating($holding) { _, active, _ in active = true }
          )
          .onChange(of: holding) { _, active in editing.setPressing(active) }
          .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.22, maximumDistance: 6)
              .onEnded { _ in if cell.trainingDay != nil { shake += 1 } }
          )
          .keyframeAnimator(initialValue: CGFloat.zero, trigger: shake) { view, offset in
            view.offset(x: offset)
          } keyframes: { _ in
            LinearKeyframe(-4, duration: 0.07)
            LinearKeyframe(4, duration: 0.14)
            LinearKeyframe(0, duration: 0.07)
          }
      }
    } else {
      content
    }
  }
}

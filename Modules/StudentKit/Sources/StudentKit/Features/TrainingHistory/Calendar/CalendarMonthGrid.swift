import DesignSystem
import SwiftUI

struct CalendarMonthGrid: View {
  let data: StudentCalendarData
  @Binding var viewport: CalendarViewport
  let open: (CalendarSession, UUID?) -> Void
  let choose: (Date) -> Void
  @GestureState private var movement: CGSize = .zero
  @GestureState private var pinch: MagnifyGesture.Value?
  @GestureState private var magnifying = false

  var body: some View {
    GeometryReader { proxy in
      let size = area(proxy.size)
      let view = liveViewport(size: size)
      let cell = view.tile(in: size)
      let half = size.height / max(1, cell.height) / 2
      let rows = Int(floor(view.row - half))...Int(floor(view.row + half))
      let columns = visibleColumns(view, size: size, cell: cell)
      VStack(spacing: 0) {
        ZStack(alignment: .topLeading) {
          ForEach(columns, id: \.self) { column in
            CalendarWeekday(date: view.date(week: 0, weekday: column), width: cell.width)
              .frame(width: cell.width, height: proxy.size.height - size.height)
              .offset(x: size.width / 2 + (CGFloat(column) - view.column) * cell.width)
          }
        }
        .frame(width: size.width, height: proxy.size.height - size.height, alignment: .topLeading)
        .clipped()
        .overlay(alignment: .bottom) { Divider() }
        ZStack(alignment: .topLeading) {
          ForEach(rows, id: \.self) { week in
            ForEach(columns, id: \.self) { column in
              let date = view.date(week: week, weekday: column)
              let left = size.width / 2 + (CGFloat(column) - view.column) * cell.width
              let top = size.height / 2 + (CGFloat(week) - view.row) * cell.height
              CalendarDayTile(
                date: date, sessions: data.sessions[date] ?? [], moved: data.moved[date] ?? [],
                size: cell, today: date == data.today,
                showMonth: data.calendar.component(.day, from: date) == 1,
                open: open, choose: { choose(date) }
              )
              .opacity(fade(x: left, y: top, size: size, cell: cell))
              .offset(x: left, y: top)
            }
          }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
        .contentShape(.rect)
        // A drag can finish inside the same wide capsule. Give gestures priority
        // so lifting after a pan or pinch cannot also activate that exercise.
        .highPriorityGesture(pan(in: size).simultaneously(with: zoom(in: size)))
      }
    }
  }

  private func area(_ container: CGSize) -> CGSize {
    CGSize(
      width: max(1, container.width),
      height: max(
        1, container.height - (viewport.compact ? CalendarSpace.point32 : CalendarSpace.point56)))
  }

  private func visibleColumns(_ view: CalendarViewport, size: CGSize, cell: CGSize) -> Range<Int> {
    let half = size.width / cell.width / 2
    return max(0, Int(floor(view.column - half)))..<min(7, Int(ceil(view.column + half)))
  }

  private func fade(x: CGFloat, y: CGFloat, size: CGSize, cell: CGSize) -> Double {
    let visibleX = min(x + cell.width, size.width - x) / cell.width
    let visibleY = min(y + cell.height, size.height - y) / cell.height
    return min(1, 0.24 + 1.4 * min(visibleX, visibleY))
  }

  private func liveViewport(size: CGSize) -> CalendarViewport {
    var visible = viewport
    if let pinch {
      visible.zoom(pinch.magnification, around: pinch.startLocation, in: size)
    } else if !magnifying {
      visible.drag(movement, in: size)
    }
    return visible
  }

  private func pan(in size: CGSize) -> some Gesture {
    DragGesture(minimumDistance: 6)
      .updating($movement) { value, state, _ in state = value.translation }
      .onEnded { value in
        guard !magnifying, pinch == nil else { return }
        viewport.drag(value.translation, in: size)
      }
  }

  private func zoom(in size: CGSize) -> some Gesture {
    MagnifyGesture(minimumScaleDelta: 0.01)
      .updating($pinch) { value, state, _ in state = value }
      .updating($magnifying) { _, state, _ in state = true }
      .onEnded { value in
        viewport.zoom(value.magnification, around: value.startLocation, in: size)
      }
  }
}

private struct CalendarWeekday: View {
  let date: Date
  let width: CGFloat
  var body: some View {
    let wide = width > 212
    VStack(spacing: CalendarSpace.space1) {
      Text(date, format: .dateTime.weekday(.abbreviated))
        .font(width < 105 ? .caption.bold() : .subheadline.bold())
      if width >= 105 {
        HStack(spacing: 0) {
          Text(StudentStrings.localized(.calendarAction))
          Spacer(minLength: 0)
          Text(StudentStrings.localized(.calendarSets)).frame(width: width * 0.18)
          Text(StudentStrings.localized(.calendarLoad) + " kg")
            .frame(width: width * 0.18, alignment: .trailing)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(CalendarStyle.secondary)
        .padding(.horizontal, wide ? CalendarSpace.point26 : CalendarSpace.space2)
      }
    }
    .lineLimit(1)
    .minimumScaleFactor(0.55)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .overlay(alignment: .leading) { CalendarStyle.hairline.frame(width: 0.65) }
  }
}

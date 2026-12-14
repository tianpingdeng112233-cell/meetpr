import DesignSystem
import SwiftUI

struct CalendarDayTile: View {
  let date: Date
  let sessions: [CalendarSession]
  let moved: [CalendarSession]
  let size: CGSize
  let today: Bool
  let showMonth: Bool
  let open: (CalendarSession, UUID?) -> Void
  let choose: () -> Void

  var body: some View {
    let compact = size.width < 105
    let wide = size.width > 212
    let session = sessions.first { $0.state == .active } ?? sessions.first
    let header = min(size.height * 0.16, wide ? CalendarSpace.point52 : CalendarSpace.point28)
    let inset = compact ? CalendarSpace.point2 : wide ? CalendarSpace.point10 : CalendarSpace.space1
    let gap = min(size.height * 0.022, CalendarSpace.space3)
    let footer = !moved.isEmpty || sessions.count > 1
    let height = size.height - header - (footer ? min(header, CalendarSpace.point30) : 0)
    let rows = CGFloat(max(6, session?.moves.count ?? 0))
    let rowHeight = max(1, (height - rows * gap) / rows)
    VStack(spacing: 0) {
      Button {
        if sessions.count > 1 {
          choose()
        } else if let session {
          open(session, nil)
        } else if let link = moved.first {
          open(link, nil)
        }
      } label: {
        CalendarDateLabel(
          date: date, session: session, today: today, showMonth: showMonth, width: size.width
        )
        .frame(maxWidth: .infinity, minHeight: header, maxHeight: header)
        .contentShape(.rect)
      }
      .allowsHitTesting(session != nil || !moved.isEmpty)
      if let session {
        VStack(spacing: gap) {
          ForEach(session.moves) { move in
            Button {
              open(session, move.id)
            } label: {
              CalendarPill(
                move: move, width: size.width, height: rowHeight,
                selected: session.currentMove == move.id
              )
            }
            .accessibilityLabel(move.name)
            .accessibilityIdentifier("calendar.move.\(move.id)")
          }
        }
        .padding(.horizontal, inset)
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .top)
      } else {
        Text(StudentStrings.localized(.calendarRest))
          .font(compact ? .caption2 : .subheadline)
          .foregroundStyle(CalendarStyle.secondary.opacity(0.65))
          .opacity(moved.isEmpty ? 1 : 0)
          .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .top)
      }
      if footer {
        Button {
          if sessions.count > 1 || moved.count > 1 {
            choose()
          } else if let link = moved.first {
            open(link, nil)
          }
        } label: {
          HStack(spacing: CalendarSpace.point2) {
            if let first = moved.first {
              Image(systemName: "arrow.turn.down.right")
              if !compact { Text(StudentStrings.localized(.calendarMoved)) }
              Text(first.date, format: .dateTime.month(.defaultDigits).day())
            }
            if sessions.count > 1 {
              Text("+\(sessions.count - 1)")
              if !compact { Text(StudentStrings.localized(.calendarMore)) }
            }
          }
          .font(.caption)
          .foregroundStyle(.secondary)
          .minimumScaleFactor(0.55)
          .lineLimit(1)
          .frame(maxWidth: .infinity, minHeight: min(header, CalendarSpace.point30))
          .contentShape(.rect)
        }
      }
    }
    .buttonStyle(.plain)
    .frame(width: size.width, height: size.height, alignment: .top)
    .clipped()
    .overlay(alignment: .top) { CalendarStyle.hairline.frame(height: 0.65) }
    .overlay(alignment: .leading) { CalendarStyle.hairline.frame(width: 0.65) }
  }
}

private struct CalendarDateLabel: View {
  let date: Date
  let session: CalendarSession?
  let today: Bool
  let showMonth: Bool
  let width: CGFloat

  var body: some View {
    let wide = width > 212
    HStack(spacing: width < 105 ? CalendarSpace.point3 : CalendarSpace.space2) {
      if let session {
        CalendarMark(state: session.state)
          .font(wide ? .footnote.bold() : .caption2)
          .imageScale(wide ? .medium : .small)
          .accessibilityLabel(
            StudentStrings.localized(
              session.state == .done
                ? .calendarDone : session.state == .pending ? .calendarPending : .calendarActive))
      }
      Group {
        if width < 105 && !showMonth {
          Text(verbatim: String(WorkoutDatePolicy.deviceCalendar.component(.day, from: date)))
        } else {
          Text(date, format: .dateTime.month(.abbreviated).day())
        }
      }
      .font(wide ? .title3.bold() : .caption.bold())
      .underline(today)
      if wide, let day = session?.day, let number = session?.number {
        Text(verbatim: "W\(day.weekNumber)D\(number)")
          .font(.caption)
          .foregroundStyle(CalendarStyle.secondary)
      }
    }
    .lineLimit(1)
    .minimumScaleFactor(0.6)
  }
}

struct CalendarPill: View {
  let move: CalendarMove
  let width: CGFloat
  let height: CGFloat
  let selected: Bool

  var body: some View {
    let compact = width < 105
    let wide = width > 212
    HStack(spacing: wide ? CalendarSpace.space1 : CalendarSpace.point1) {
      Text(wide ? move.name : move.shortName)
        .frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
      if !compact {
        CalendarBlocks(
          move: move, setsWidth: width * 0.18, weightWidth: width * 0.18,
          maxBlocks: max(1, Int(height / (wide ? 18 : 11))))
      }
    }
    .font(wide ? .body.weight(.semibold) : .caption2.weight(.semibold))
    .monospacedDigit()
    .lineLimit(1)
    .minimumScaleFactor(compact ? 0.7 : 0.52)
    .padding(
      .horizontal,
      wide ? CalendarSpace.space4 : compact ? CalendarSpace.point1 : CalendarSpace.space1
    )
    .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
    .background(selected ? CalendarStyle.selected : CalendarStyle.pill, in: .capsule)
    .contentShape(.rect)
  }
}

struct CalendarBlocks: View {
  let move: CalendarMove
  let setsWidth: CGFloat
  let weightWidth: CGFloat
  var maxBlocks = Int.max

  var body: some View {
    VStack(spacing: 0) {
      ForEach(move.blocks.prefix(maxBlocks).indices, id: \.self) { idx in
        let block = move.blocks[idx]
        HStack(spacing: 0) {
          Text(block.setsText).foregroundStyle(CalendarStyle.secondary).frame(width: setsWidth)
          Text(block.weight + (idx + 1 == maxBlocks && move.blocks.count > maxBlocks ? "…" : ""))
            .frame(width: weightWidth, alignment: .trailing)
        }
      }
    }
    .lineLimit(1)
    .minimumScaleFactor(0.5)
    .monospacedDigit()
  }
}

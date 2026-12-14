import DesignSystem
import SwiftUI

struct CalendarYearGrid: View {
  let data: StudentCalendarData
  let date: Date
  let select: (Date) -> Void

  var body: some View {
    let start = data.calendar.dateInterval(of: .year, for: date)?.start ?? date
    ScrollView {
      LazyVGrid(
        columns: Array(repeating: .init(.flexible(), spacing: CalendarSpace.space2), count: 3),
        spacing: CalendarSpace.space2
      ) {
        ForEach(0..<12, id: \.self) { offset in
          let month = data.calendar.date(byAdding: .month, value: offset, to: start) ?? start
          Button {
            select(month)
          } label: {
            CalendarMiniMonth(data: data, month: month)
              .padding(.vertical, CalendarSpace.space1)
              .background(
                data.calendar.isDate(date, equalTo: month, toGranularity: .month)
                  ? CalendarStyle.pill : .clear, in: .rect(cornerRadius: CalendarSpace.space3))
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("calendar.year.\(offset + 1)")
        }
      }
      .padding(CalendarSpace.space2)
    }
  }
}

private struct CalendarMiniMonth: View {
  let data: StudentCalendarData
  let month: Date

  var body: some View {
    let count = data.calendar.range(of: .day, in: .month, for: month)?.count ?? 0
    let offset = (data.calendar.component(.weekday, from: month) + 5) % 7
    VStack(alignment: .leading, spacing: CalendarSpace.space2) {
      Text(month, format: .dateTime.month(.abbreviated))
        .font(.subheadline.bold()).padding(.leading, CalendarSpace.space1)
      Grid(horizontalSpacing: 0, verticalSpacing: CalendarSpace.point2) {
        ForEach(0..<6, id: \.self) { week in
          GridRow {
            ForEach(0..<7, id: \.self) { column in
              let index = week * 7 + column - offset
              let day = data.calendar.date(byAdding: .day, value: index, to: month) ?? month
              let entries = data.sessions[day] ?? []
              let state = entries.first { $0.state == .active }?.state ?? entries.first?.state
              VStack(spacing: CalendarSpace.point1) {
                Text(verbatim: String(index + 1))
                  .font(.caption2.weight(state == nil ? .regular : .semibold))
                  .underline(day == data.today)
                  .lineLimit(1).minimumScaleFactor(0.65)
                Circle()
                  .fill(
                    state == .done
                      ? CalendarStyle.success
                      : state == .active
                        ? CalendarStyle.active : CalendarStyle.secondary.opacity(0.5)
                  )
                  .frame(width: CalendarSpace.space1, height: CalendarSpace.space1)
                  .opacity(state == nil && data.moved[day] == nil ? 0 : 1)
              }
              .opacity((0..<count).contains(index) ? 1 : 0)
              .frame(maxWidth: .infinity)
            }
          }
        }
      }
    }
    .contentShape(.rect)
  }
}

import DesignSystem
import SwiftUI

typealias CalendarSpace = MeetPRSpacing

enum CalendarStyle {
  static let ink = Color.MeetPR.textPrimary
  static let paper = Color.MeetPR.surfaceCard
  static let secondary = Color.MeetPR.textSecondary
  static let hairline = ink.opacity(0.16)
  static let pill = secondary.opacity(0.095)
  static let selected = secondary.opacity(0.17)
  static let success = Color.MeetPR.success
  static let active = Color.MeetPR.gold400
}

struct CalendarMark: View {
  let state: CalendarSession.State
  var label = false
  var legend = false

  var body: some View {
    HStack(spacing: CalendarSpace.space1) {
      switch state {
      case .done:
        Image(systemName: "checkmark.circle.fill").foregroundStyle(CalendarStyle.success)
        if label { Text(StudentStrings.localized(legend ? .calendarTrained : .calendarDone)) }
      case .active:
        Image(systemName: "circle.inset.filled").foregroundStyle(CalendarStyle.active)
        if label { Text(StudentStrings.localized(.calendarActive)) }
      case .pending:
        Image(systemName: "circle").foregroundStyle(CalendarStyle.secondary.opacity(0.76))
        if label { Text(StudentStrings.localized(.calendarPending)) }
      }
    }
    .foregroundStyle(CalendarStyle.secondary)
    .lineLimit(1)
    .minimumScaleFactor(0.65)
  }
}

struct CalendarSegments: View {
  @Environment(\.colorScheme) private var appearance
  let yearly: Bool
  let select: (Bool) -> Void
  var body: some View {
    HStack(spacing: 0) {
      ForEach([false, true], id: \.self) { year in
        Button {
          select(year)
        } label: {
          Text(StudentStrings.localized(year ? .calendarYear : .calendarMonth))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(year == yearly ? CalendarStyle.ink : CalendarStyle.secondary)
            .frame(maxWidth: .infinity, minHeight: CalendarSpace.point30)
            .background {
              if year == yearly {
                Capsule().fill(appearance == .dark ? Color.white.opacity(0.19) : .white)
                  .overlay { Capsule().fill(.primary.opacity(0.015)) }
                  .shadow(color: .black.opacity(0.09), radius: 2, y: 1)
              }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(year == yearly ? .isSelected : [])
        .accessibilityIdentifier(year ? "calendar.year" : "calendar.month")
      }
    }
    .padding(CalendarSpace.point3)
    .background(CalendarStyle.pill, in: .capsule)
    .frame(width: CalendarSpace.point56 * 2)
    .frame(minHeight: CalendarSpace.minimumHitTarget)
  }
}

struct CalendarPeriodButton: View {
  let date: Date
  let yearly: Bool
  var statistics = false
  let choose: (Date) -> Void
  @State private var presented = false

  var body: some View {
    Button {
      presented = true
    } label: {
      HStack(spacing: CalendarSpace.point6) {
        if yearly {
          Text(date, format: .dateTime.year())
        } else if statistics {
          Text(date, format: .dateTime.year().month(.abbreviated))
        } else {
          Text(date, format: .dateTime.month(.abbreviated))
        }
        Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(.secondary)
      }
      .font(statistics ? .title3.bold() : .title2.bold())
      .lineLimit(1)
      .minimumScaleFactor(0.7)
      .frame(minHeight: CalendarSpace.minimumHitTarget)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("calendar.pick")
    .sheet(isPresented: $presented) {
      CalendarPeriodPicker(date: date, yearly: yearly) { date in
        presented = false
        choose(date)
      }
      .presentationDetents([.medium])
      .presentationDragIndicator(.visible)
    }
  }
}

private struct CalendarPeriodPicker: View {
  let date: Date
  let yearly: Bool
  let choose: (Date) -> Void
  @Environment(\.calendar) private var calendar
  @State private var offset = 0

  var body: some View {
    let anchor = calendar.dateInterval(of: .year, for: date)?.start ?? date
    let page = calendar.date(byAdding: .year, value: offset, to: anchor) ?? date
    VStack(spacing: CalendarSpace.space3) {
      HStack {
        Button(StudentStrings.localized(.calendarPreviousYear), systemImage: "chevron.left") {
          offset -= yearly ? 12 : 1
        }
        Spacer()
        Text(page, format: .dateTime.year()).font(.title2.bold())
        Spacer()
        Button(StudentStrings.localized(.calendarNextYear), systemImage: "chevron.right") {
          offset += yearly ? 12 : 1
        }
      }
      .buttonStyle(.bordered)
      .labelStyle(.iconOnly)
      LazyVGrid(
        columns: Array(repeating: .init(.flexible()), count: 3), spacing: CalendarSpace.space2
      ) {
        ForEach(0..<12, id: \.self) { idx in
          let option =
            calendar.date(
              byAdding: yearly ? .year : .month, value: yearly ? idx - 5 : idx, to: page) ?? page
          let picked = calendar.isDate(
            option, equalTo: date, toGranularity: yearly ? .year : .month)
          Button {
            choose(option)
          } label: {
            Text(option, format: yearly ? .dateTime.year() : .dateTime.month(.abbreviated))
              .font(.body.weight(picked ? .bold : .regular))
              .frame(maxWidth: .infinity, minHeight: CalendarSpace.minimumHitTarget)
              .background(picked ? CalendarStyle.selected : CalendarStyle.pill, in: .capsule)
          }
          .buttonStyle(.plain)
        }
      }
    }
    .padding(CalendarSpace.pageHorizontal)
    .tint(CalendarStyle.ink)
  }
}

struct CalendarSubpageBar: View {
  let title: StudentStrings.Key
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(spacing: 0) {
      ZStack {
        Text(StudentStrings.localized(title)).font(.headline)
        HStack {
          Button {
            dismiss()
          } label: {
            Label(StudentStrings.localized(.calendarCalendar), systemImage: "chevron.left")
              .font(.subheadline)
              .frame(minHeight: CalendarSpace.minimumHitTarget)
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("calendar.back")
          Spacer()
        }
      }
      .padding(.horizontal, CalendarSpace.space4)
      Divider()
    }
    .background(CalendarStyle.paper)
  }
}

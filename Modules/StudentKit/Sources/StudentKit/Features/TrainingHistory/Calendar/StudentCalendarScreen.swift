import DesignSystem
import SwiftUI

struct CalendarTabBarHiddenKey: PreferenceKey {
  static let defaultValue = Set<StudentTab>()
  static func reduce(value: inout Set<StudentTab>, nextValue: () -> Set<StudentTab>) {
    value.formUnion(nextValue())
  }
}

struct StudentCalendarScreen: View {
  let data: StudentCalendarData
  let viewModel: TrainingHistoryViewModel
  let studentID: UUID
  @State private var viewport: CalendarViewport
  @State private var yearly = false
  @State private var statistics = false
  @State private var selected: Selection?
  @State private var multiple: Date?
  @Environment(\.dismiss) private var dismiss

  private struct Selection: Identifiable, Hashable {
    let id: UUID
    let date: Date
    let move: UUID?
  }

  init(data: StudentCalendarData, viewModel: TrainingHistoryViewModel, studentID: UUID) {
    self.data = data
    self.viewModel = viewModel
    self.studentID = studentID
    _viewport = State(initialValue: CalendarViewport(date: data.focus, calendar: data.calendar))
  }

  var body: some View {
    VStack(spacing: 0) {
      ZStack {
        HStack(spacing: 0) {
          Button(StudentStrings.localized(.calendarBack), systemImage: "chevron.left") { dismiss() }
            .labelStyle(.iconOnly)
            .font(.subheadline.weight(.semibold))
            .frame(width: CalendarSpace.point30, height: CalendarSpace.minimumHitTarget)
            .contentShape(.rect)
          CalendarPeriodButton(date: viewport.centerDate, yearly: yearly) { date in
            viewport.jump(to: date, overview: true)
          }
          Spacer(minLength: 0)
          Button {
            statistics = true
          } label: {
            HStack(spacing: CalendarSpace.point6) {
              Image(systemName: "chart.bar.fill").font(.caption)
              Text(StudentStrings.localized(.calendarStats)).font(.subheadline.bold())
            }
            .padding(.horizontal, CalendarSpace.point14)
            .frame(minHeight: CalendarSpace.point36)
            .background(CalendarStyle.pill, in: .capsule)
            .frame(minHeight: CalendarSpace.minimumHitTarget)
          }
          .accessibilityIdentifier("calendar.stats")
        }
        .padding(.leading, CalendarSpace.space1)
        .padding(.trailing, CalendarSpace.space4)
        CalendarSegments(yearly: yearly) { year in
          if !year && !yearly {
            viewport.jump(
              to: viewport.overview ? data.focus : viewport.centerDate,
              overview: !viewport.overview)
          }
          yearly = year
        }
      }
      .buttonStyle(.plain)
      HStack(spacing: CalendarSpace.space4) {
        CalendarMark(state: .done, label: true, legend: true)
        CalendarMark(state: .active, label: true)
        CalendarMark(state: .pending, label: true)
        Spacer(minLength: 0)
      }
      .font(.caption)
      .padding(.horizontal, CalendarSpace.space4)
      .padding(.top, CalendarSpace.space1)
      .padding(.bottom, CalendarSpace.space3)
      Divider()
      if yearly {
        CalendarYearGrid(data: data, date: viewport.centerDate) { month in
          viewport.jump(to: month, overview: true)
          yearly = false
        }
      } else {
        CalendarMonthGrid(data: data, viewport: $viewport, open: open) { multiple = $0 }
      }
    }
    .background(CalendarStyle.paper)
    .foregroundStyle(CalendarStyle.ink)
    .environment(\.calendar, data.calendar)
    .confirmationDialog(
      StudentStrings.localized(.calendarDetail),
      isPresented: Binding(get: { multiple != nil }, set: { if !$0 { multiple = nil } }),
      presenting: multiple
    ) { date in
      ForEach(choices(on: date)) { session in
        Button(title(for: session)) { open(session, move: nil) }
      }
    }
    .navigationDestination(item: $selected) { selection in
      if let session = data.sessions[selection.date]?.first(where: { $0.id == selection.id }) {
        CalendarSessionDetail(data: data, session: session, move: selection.move)
      }
    }
    .navigationDestination(isPresented: $statistics) {
      CalendarStatsScreen(
        data: data, date: viewport.centerDate, yearly: yearly, model: viewModel,
        studentID: studentID)
    }
  }

  private func choices(on date: Date) -> [CalendarSession] {
    let sessions = data.sessions[date] ?? []
    return sessions + (data.moved[date] ?? [])
  }

  private func title(for session: CalendarSession) -> String {
    let name = session.moves.first?.name ?? StudentStrings.localized(.calendarDetail)
    return [StudentFormatting.monthDay(session.date), name].joined(separator: " · ")
  }

  private func open(_ session: CalendarSession, move: UUID?) {
    selected = Selection(id: session.id, date: session.date, move: move)
  }
}

import DesignSystem
import SwiftUI

/// Use an account- and mode-specific storage key. The list binding also lets a link
/// in the caller's content select a day in another month.
struct WorkoutCalendar<Target: Hashable & Sendable, ListContent: View, Empty: View, Trailing: View>:
  View
{
  let data: WorkoutCalendarData<Target>
  let onBack: (() -> Void)?
  let onTap: (Target) -> Void
  let listContent: (Binding<Date>) -> ListContent
  let empty: () -> Empty
  let trailing: (Date) -> Trailing

  @AppStorage private var mode: WorkoutCalendarMode
  @State private var month: Date
  @State private var selected: Date?
  @State private var showingMenu = false
  @State private var pickingMonth = false
  @State private var jump: WorkoutCalendarJump
  @State private var showToday = false

  init(
    data: WorkoutCalendarData<Target>, storageKey: String, onBack: (() -> Void)? = nil,
    onTap: @escaping (Target) -> Void,
    @ViewBuilder listContent: @escaping (Binding<Date>) -> ListContent,
    @ViewBuilder empty: @escaping () -> Empty,
    @ViewBuilder trailing: @escaping (Date) -> Trailing
  ) {
    self.data = data
    self.onBack = onBack
    self.onTap = onTap
    self.listContent = listContent
    self.empty = empty
    self.trailing = trailing
    _mode = AppStorage(wrappedValue: .names, storageKey)
    _month = State(initialValue: data.initialMonth)
    _jump = State(initialValue: WorkoutCalendarJump(month: data.initialMonth))
  }

  var body: some View {
    VStack(spacing: 0) {
      WorkoutCalendarHeader(
        month: month, calendar: data.range.calendar, mode: mode,
        showMenu: { showingMenu = true }, onBack: onBack,
        open: { pickingMonth = true }, trailing: trailing
      ).calendarTypeSize()
      WorkoutWeekdays(calendar: data.range.calendar).calendarTypeSize()
      if mode == .list {
        WorkoutCalendarList(
          data: data, month: month, selection: selection, onTap: onTap,
          changeMonth: go, listContent: listContent, empty: empty)
      } else {
        WorkoutMonthScroll(
          data: data, mode: $mode, month: $month, showToday: $showToday,
          jump: jump, onTap: onTap
        )
        .overlay(alignment: .bottom) {
          if data.days.isEmpty {
            empty().padding(.horizontal, 18).padding(.bottom, 18)
          }
        }
      }
    }
    .overlay(alignment: .bottomLeading) {
      if data.todayWeek != nil && (mode == .list ? month != data.initialMonth : showToday) {
        Button {
          go(to: data.initialMonth)
          if mode == .list { selected = data.today }
        } label: {
          Text(String(localized: "history.today", bundle: .module))
            .font(.MeetPR.body(size: 16, weight: .semibold))
            .padding(.horizontal, 20).frame(minHeight: 44)
            .foregroundStyle(Color.MeetPR.workoutActionText)
            .background(Color.MeetPR.workoutAction, in: .capsule)
            .overlay { Capsule().strokeBorder(Color.MeetPR.gold500, lineWidth: 1.3) }
        }.padding(.leading, 16).padding(.bottom, data.days.isEmpty && mode != .list ? 102 : 14)
      }
    }
    .accessibilityHidden(showingMenu)
    .overlay {
      if showingMenu {
        WorkoutModeMenu(
          mode: mode,
          select: { option in
            mode = option
            showingMenu = false
          }, close: { showingMenu = false })
      }
    }
    .buttonStyle(.plain).foregroundStyle(Color.MeetPR.textPrimary)
    .background(Color.MeetPR.bgBase.ignoresSafeArea())
    .sheet(isPresented: $pickingMonth) {
      WorkoutMonthPicker(range: data.range, month: month, choose: go).calendarTypeSize()
    }
    .onChange(of: mode) { old, new in
      if new == .list { selected = nil }
      if old == .list { jump = WorkoutCalendarJump(month: month) }
    }
    .onChange(of: data.range) {
      if !data.range.bounds.contains(month) { go(to: data.initialMonth) }
    }
  }

  private var selection: Binding<Date> {
    Binding(
      get: { selected ?? data.selection(in: month) },
      set: { date in
        let destination = data.range.month(of: date)
        guard data.range.bounds.contains(destination) else { return }
        month = destination
        selected = data.range.calendar.startOfDay(for: date)
      })
  }

  private func go(to month: Date) {
    self.month = month
    selected = nil
    jump = WorkoutCalendarJump(month: month)
  }
}

struct WorkoutCalendarJump: Equatable {
  let month: Date
  let id = UUID()
}

private struct WorkoutCalendarList<Target: Hashable & Sendable, ListContent: View, Empty: View>:
  View
{
  let data: WorkoutCalendarData<Target>
  let month: Date
  let selection: Binding<Date>
  let onTap: (Target) -> Void
  let changeMonth: (Date) -> Void
  let listContent: (Binding<Date>) -> ListContent
  let empty: () -> Empty

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 0) {
        ForEach(data.range.weeks(in: month)) { week in
          WorkoutWeekView(
            data: data, week: week, mode: .list, onTap: onTap,
            selected: selection.wrappedValue, select: { selection.wrappedValue = $0 })
        }
      }.calendarTypeSize().contentShape(.rect)
        .simultaneousGesture(
          DragGesture(minimumDistance: 24).onEnded { value in
            let delta = value.translation
            guard abs(delta.width) > max(40, abs(delta.height)),
              let next = data.range.shift(month, by: delta.width < 0 ? 1 : -1)
            else { return }
            changeMonth(next)
          })
      Divider()
      if data.days.isEmpty {
        empty().padding(.horizontal, 18).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        listContent(selection).id(selection.wrappedValue)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      }
    }
  }
}

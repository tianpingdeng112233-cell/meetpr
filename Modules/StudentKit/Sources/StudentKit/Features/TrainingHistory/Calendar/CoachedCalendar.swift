import Foundation

enum HistoryTarget: Hashable, Sendable {
  case choose(Date)
  case detail(Date, UUID, UUID?)
}

extension CalendarSession {
  var status: String {
    switch state {
    case .done: StudentStrings.localized(.calendarDone)
    case .active: StudentStrings.localized(.calendarActive)
    case .pending: StudentStrings.localized(.calendarPending)
    }
  }

  var destination: HistoryTarget { .detail(date, id, nil) }

  func movedText(calendar: Calendar) -> String {
    let day = StudentFormatting.monthDay(date, timeZone: calendar.timeZone)
    return "\(code) \(StudentStrings.localized(.calendarMoved)) \(day)"
  }

  var label: WorkoutCalendarDay<HistoryTarget>.Entry {
    let style: WorkoutCalendarDay<HistoryTarget>.Style =
      switch state {
      case .done: .filled
      case .pending: .outline
      case .active: .green
      }
    return .label(
      code, style: style,
      moves: moves.map { move in
        .init(
          name: move.name,
          segments: move.historyBlocks.map {
            // A narrow column would otherwise leave the number alone on its own line.
            .init(
              setsAndReps: $0.setsText,
              weight: $0.weight.replacing("RPE ", with: "RPE\u{A0}")
                .replacing("RIR ", with: "RIR\u{A0}"))
          }, target: .detail(date, id, move.id))
      }, target: destination, spoken: "\(code) \(status)")
  }

  func link(from origin: Date, calendar: Calendar) -> WorkoutCalendarDay<HistoryTarget>.Entry {
    let day = calendar.component(.day, from: date)
    let text =
      calendar.isDate(origin, equalTo: date, toGranularity: .month)
      ? StudentStrings.replacing(.historyDay, values: [String(day)])
      : "\(calendar.component(.month, from: date))/\(day)"
    return .jump(text, target: destination, spoken: movedText(calendar: calendar))
  }

  var listSummary: String {
    let total = sets.count
    let count = sets.count(where: \.recorded)
    let progress =
      state == .pending || count == total || (state == .done && count == 0)
      ? String(total) : "\(count)/\(total)"
    var text = "\(status) · \(progress) \(StudentStrings.localized(.calendarSet))"
    if state == .done, let minutes {
      text += " · ≈\(max(1, Int(minutes.rounded()))) \(StudentStrings.localized(.calendarMinutes))"
    }
    return text
  }
}

extension WorkoutCalendarData where Target == HistoryTarget {
  init(
    sessions: [Date: [CalendarSession]], moved: [Date: [CalendarSession]],
    today: Date, calendar: Calendar
  ) {
    var days = [Date: WorkoutCalendarDay<Target>]()
    for date in Set(sessions.keys).union(moved.keys) {
      let actual = sessions[date] ?? []
      let movedHere = moved[date] ?? []
      let entries = actual.map(\.label) + movedHere.map { $0.link(from: date, calendar: calendar) }
      let only = actual.first ?? movedHere.first
      days[date] = .init(
        entries: entries,
        target: entries.count > 1 ? .choose(date) : only?.destination)
    }
    self.init(days: days, today: today, calendar: calendar)
  }

  init(days: [Date: WorkoutCalendarDay<Target>], today: Date, calendar: Calendar) {
    let next = calendar.date(byAdding: .month, value: 1, to: today) ?? today
    let start = min(today, days.keys.min() ?? today)
    let end = max(next, days.keys.max() ?? today)
    self.init(range: start...end, days: days, today: today, calendar: calendar)
  }
}

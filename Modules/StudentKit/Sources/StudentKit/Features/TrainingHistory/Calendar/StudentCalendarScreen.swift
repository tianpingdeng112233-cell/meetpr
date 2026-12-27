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
  @State private var selected: HistoryTarget?
  @State private var statistics: Date?
  @State private var multiple: Choice?
  @State private var afterDismiss: HistoryTarget?
  @Environment(\.dismiss) private var dismiss

  private struct Choice: Identifiable { let id: Date }

  var body: some View {
    WorkoutCalendar(
      data: data.grid, storageKey: "student.coached.calendar.\(studentID)",
      onBack: { dismiss() }, onTap: open,
      listContent: { selection in
        CalendarDayList(data: data, selection: selection, open: open)
      },
      empty: {
        HStack(spacing: 12) {
          Image(systemName: "calendar").font(.system(size: 19, weight: .medium))
            .foregroundStyle(Color.MeetPR.workoutActionText)
            .frame(width: 44, height: 44)
            .background(Color.MeetPR.workoutAction, in: .circle)
            .accessibilityHidden(true)
          Text(StudentStrings.localized(.e1rmSourceHistoryEmpty))
            .font(.MeetPR.body(size: 16, weight: .semibold))
            .foregroundStyle(Color.MeetPR.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 16))
        // The card floats over a page of the same color.
        .shadow(color: .black.opacity(0.16), radius: 17, y: 10)
      },
      trailing: { month in
        Button {
          statistics = month
        } label: {
          HStack(spacing: 6) {
            Image(systemName: "chart.bar.fill").font(.caption)
            Text(StudentStrings.localized(.calendarStats)).font(.subheadline.bold())
          }
          .padding(.horizontal, 14).frame(minHeight: 42)
          .foregroundStyle(Color.MeetPR.workoutActionText)
          .background(Color.MeetPR.workoutAction, in: .capsule)
          .overlay { Capsule().strokeBorder(Color.MeetPR.gold500, lineWidth: 1.3) }
          .frame(minHeight: 44)
        }
        .accessibilityIdentifier("calendar.stats")
      }
    )
    .id(data.today)
    .environment(\.calendar, data.calendar)
    .sheet(
      item: $multiple,
      onDismiss: {
        if let afterDismiss { selected = afterDismiss }
        afterDismiss = nil
      },
      content: { choice in
        let date = choice.id
        let sessions = (data.sessions[date] ?? []) + (data.moved[date] ?? [])
        CalendarChoiceSheet(date: date, sessions: sessions) { target in
          afterDismiss = target
          multiple = nil
        }
      }
    )
    .navigationDestination(item: $selected) { target in
      if case .detail(let date, let id, let move) = target,
        let session = data.sessions[date]?.first(where: { $0.id == id })
      {
        CalendarSessionDetail(data: data, session: session, move: move)
      }
    }
    .navigationDestination(item: $statistics) { month in
      CalendarStatsScreen(
        data: data, date: month, yearly: false, model: viewModel,
        studentID: studentID)
    }
  }

  private func open(_ target: HistoryTarget) {
    switch target {
    case .choose(let date): multiple = Choice(id: date)
    case .detail: selected = target
    }
  }
}

private struct CalendarChoiceSheet: View {
  let date: Date
  let sessions: [CalendarSession]
  let select: (HistoryTarget?) -> Void
  var body: some View {
    VStack(spacing: 10) {
      HStack {
        Text(date, format: .dateTime.month(.abbreviated).day().weekday(.abbreviated))
          .font(.headline)
        Spacer()
        Button(StudentStrings.localized(.calendarClose)) { select(nil) }
          .padding(.horizontal, 18).frame(minHeight: 44)
          .background(Color.MeetPR.surfaceCard, in: .capsule)
      }
      ScrollView {
        VStack(spacing: 0) {
          ForEach(sessions) { session in
            if session.id != sessions.first?.id { Divider() }
            Button {
              select(session.destination)
            } label: {
              HStack {
                VStack(alignment: .leading, spacing: 4) {
                  Text(session.code).font(.headline)
                  Text(session.moves.map(\.name).joined(separator: " · "))
                    .font(.footnote).foregroundStyle(CalendarStyle.secondary).lineLimit(2)
                }
                Spacer()
                CalendarStatus(session: session, summary: false)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
              }.frame(minHeight: 68).contentShape(.rect)
            }
          }
        }.padding(.horizontal, 14)
          .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 16))
      }
    }
    .foregroundStyle(CalendarStyle.ink).buttonStyle(.plain)
    .padding(18).background(Color.MeetPR.bgBase.ignoresSafeArea())
    .presentationDetents([.height(CGFloat(min(4, sessions.count)) * 70 + 110), .large])
    .presentationDragIndicator(.visible)
  }
}

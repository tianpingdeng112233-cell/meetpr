import DesignSystem
import SwiftUI

#if DEBUG
  #Preview("Workout calendar") {
    WorkoutCalendarSample()
  }

  struct WorkoutCalendarSample: View {
    typealias Day = WorkoutCalendarDay<String>

    private let calendar = Calendar(identifier: .gregorian)
    @State private var tapped = ""

    private func date(_ day: Int, month: Int = 12) -> Date {
      calendar.date(from: DateComponents(year: 2026, month: month, day: day)) ?? .now
    }

    private var sample: WorkoutCalendarData<String> {
      let segments = [Day.Segment(setsAndReps: "3×5", weight: "140")]
      let moves = [
        Day.Move(name: "竞技深蹲", segments: segments, target: "竞技深蹲"),
        Day.Move(name: "腿举", segments: segments), Day.Move(name: "腿弯举", segments: segments),
      ]
      var days = [Date: Day]()
      for number in [2, 4, 6, 7, 10, 11, 13, 15, 16, 18, 20, 21, 23, 25, 27, 28, 30] {
        let code = "W\((number + 6) / 7)D\((number % 4) + 1)"
        let style: Day.Style = number == 27 ? .green : (number > 27 ? .outline : .filled)
        days[date(number)] = Day(
          entries: [
            .label(code, style: style, moves: moves, target: code)
          ], target: code)
      }
      days[date(14)] = Day(entries: [.jump("15日", target: "W3D1", spoken: "W3D1 已移到 12月15日")])
      return WorkoutCalendarData(
        range: date(1, month: 11)...date(1, month: 13),
        days: days, today: date(27), calendar: calendar)
    }

    var body: some View {
      WorkoutCalendar(
        data: sample, storageKey: "preview.workoutCalendar", onBack: {},
        onTap: { tapped = $0 },
        listContent: { date in
          Text(date.wrappedValue, format: .dateTime.month().day().weekday())
            .padding()
        },
        empty: {
          Text("还没有训练记录")
        },
        trailing: { _ in
          Button {
          } label: {
            Label(StudentStrings.localized(.calendarStats), systemImage: "chart.bar.fill")
              .padding(.horizontal, 14).frame(height: 42)
              .foregroundStyle(Color.MeetPR.workoutActionText)
              .background(Color.MeetPR.workoutAction, in: .capsule)
              .overlay { Capsule().strokeBorder(Color.MeetPR.gold500) }
          }
        }
      ).overlay(alignment: .bottom) {
        if !tapped.isEmpty { Button(tapped) { tapped = "" }.buttonStyle(.bordered) }
      }
    }
  }
#endif

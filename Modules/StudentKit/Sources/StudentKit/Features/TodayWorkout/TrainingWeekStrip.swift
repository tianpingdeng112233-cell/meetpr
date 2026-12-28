import CoreModels
import DesignSystem
import SwiftUI

struct TrainingWeekStrip: View {
  let page: TrainingSequencePage
  @Binding var position: TrainingWeekPosition
  var today: Date = WorkoutDatePolicy.gymDayToday()

  var openSetCount: (StudentPlanDay) -> Int = { _ in 0 }
  var editing: WeekDateEditing?
  var onTurn: () -> Void = {}
  var previousPlan: (() -> Void)?
  var nextPlan: (() -> Void)?

  var body: some View {
    if page.monday != nil {
      HStack(spacing: MeetPRSpacing.zero) {
        TrainingWeekArrow(
          forward: false,
          enabled: page.adjacentMonday(forward: false) != nil || previousPlan != nil,
          turn: turnPage)
        TrainingWeekCalendarRow(
          cells: page.calendarCells, today: today, editing: editing,
          vacated: page.vacatedCoachDates, onSelect: { position.selectedDayID = $0 },
          onSwipe: turnPage
        )
        .environment(
          \.weekOpenSets,
          Dictionary(
            uniqueKeysWithValues: page.calendarCells.compactMap { cell in
              guard let item = cell.trainingDay, item.state == .completed else { return nil }
              return (item.id, openSetCount(item.day))
            }))
        TrainingWeekArrow(
          forward: true,
          enabled: page.adjacentMonday(forward: true) != nil || nextPlan != nil,
          turn: turnPage)
      }
      .padding(.horizontal, -MeetPRSpacing.pageHorizontal)
      .padding(.vertical, MeetPRSpacing.space2)
    }
  }

  private func turnPage(forward: Bool) {
    guard editing?.session.calendar == nil else { return }
    guard let monday = page.adjacentMonday(forward: forward) else {
      (forward ? nextPlan : previousPlan)?()
      return
    }
    onTurn()
    position = TrainingWeekPosition(
      selectedDayID: page.selection(on: monday) ?? position.selectedDayID, monday: monday)
  }
}

private struct TrainingWeekArrow: View {
  let forward: Bool
  let enabled: Bool
  let turn: (Bool) -> Void

  var body: some View {
    Button {
      turn(forward)
    } label: {
      Image(systemName: forward ? "chevron.right" : "chevron.left")
        .font(.MeetPR.system(size: MeetPRFontMetrics.size17, weight: .bold))
        .foregroundStyle(enabled ? Color.MeetPR.textPrimary : Color.MeetPR.textDim)
        .offset(y: 10)
        .frame(width: MeetPRSpacing.point40, height: MeetPRSpacing.point64)
        .contentShape(.rect)
    }
    .buttonStyle(PressScaleButtonStyle())
    .disabled(!enabled)
    .accessibilityLabel(
      StudentStrings.localized(forward ? .trainingWeekNext : .trainingWeekPrevious))
  }
}

struct TrainingWeekHeading: View {
  let week: TrainingSequenceWeek
  let today: Date
  @Environment(\.locale) private var locale

  var body: some View {
    let status = TrainingWeekStatusPresentation(
      state: week.state,
      daysBehind: TrainingSequenceLayout.daysBehind(days: week.days.map(\.day), today: today),
      locale: locale)
    TrainingWeekHeaderLayout {
      Text("W\(week.weekNumber)")
        .font(.MeetPR.mono(size: MeetPRFontMetrics.size16, weight: .bold))
      Text(status.text)
        .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
        .foregroundStyle(
          week.state == .current ? Color.MeetPR.goldText : Color.MeetPR.textSecondary
        )
        .padding(.horizontal, MeetPRSpacing.space2)
        .padding(.vertical, MeetPRSpacing.space1)
        .background(
          week.state == .current ? Color.MeetPR.goldRGB.opacity(0.12) : Color.MeetPR.bgStack,
          in: .capsule
        )
        .accessibilityLabel(status.accessibilityLabel)
      Text("\(week.completedCount) / \(week.days.count)")
        .font(.MeetPR.mono(size: MeetPRFontMetrics.size12))
        .foregroundStyle(Color.MeetPR.textMuted)
    }
    .foregroundStyle(Color.MeetPR.textPrimary)
    .lineLimit(1)
    .minimumScaleFactor(0.3)
  }
}

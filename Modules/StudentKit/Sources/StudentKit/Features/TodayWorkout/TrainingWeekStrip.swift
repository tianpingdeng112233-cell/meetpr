import CoreModels
import DesignSystem
import SwiftUI

struct WeekDateDragging: PreferenceKey {
  static let defaultValue = false
  static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

struct TrainingWeekStrip: View {
  let page: TrainingSequencePage
  @Binding var position: TrainingWeekPosition
  var today: Date = WorkoutDatePolicy.gymDayToday()

  var openSetCount: (StudentPlanDay) -> Int = { _ in 0 }
  @State private var drag = WeekDateDrag()
  var editing: WeekDateEditing?
  var onTurn: () -> Void = {}
  var previousPlan: (() -> Void)?
  var nextPlan: (() -> Void)?

  var body: some View {
    if page.monday != nil {
      HStack(spacing: MeetPRSpacing.zero) {
        TrainingWeekArrow(
          forward: false, drag: drag,
          enabled: page.adjacentMonday(forward: false) != nil || previousPlan != nil,
          turn: turnPage)
        TrainingWeekCalendarRow(
          cells: page.calendarCells, drag: drag, today: today, editing: editing,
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
          forward: true, drag: drag,
          enabled: page.adjacentMonday(forward: true) != nil || nextPlan != nil,
          turn: turnPage)
      }
      .preference(key: WeekDateDragging.self, value: drag.source != nil)
      .coordinateSpace(name: WeekDateDrag.space)
      .onGeometryChange(for: CGSize.self) {
        $0.size
      } action: {
        drag.size = $0
      }
      .overlay(alignment: .topLeading) {
        if let source = drag.source {
          WeekDateDisc(number: PlanCalendarDayIdentity.utcCalendar.component(.day, from: source))
            .frame(width: 46, height: 46)
            .shadow(color: Color.MeetPR.gold900.opacity(0.4), radius: 10, y: 8)
            .position(drag.point)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
      .padding(.horizontal, -MeetPRSpacing.pageHorizontal)
      .padding(.vertical, MeetPRSpacing.space2)
    }
  }

  private func turnPage(forward: Bool) {
    guard drag.source == nil else { return }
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
  let drag: WeekDateDrag
  let enabled: Bool
  let turn: (Bool) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let direction = forward ? 1 : -1
    let hot = drag.canTurn(direction)
    let charging = drag.charging == direction
    let active = drag.source == nil ? enabled : hot
    Button {
      turn(forward)
    } label: {
      Image(systemName: forward ? "chevron.right" : "chevron.left")
        .font(.MeetPR.system(size: MeetPRFontMetrics.size17, weight: .bold))
        .foregroundStyle(
          hot ? Color.MeetPR.gold900 : (active ? Color.MeetPR.textPrimary : Color.MeetPR.textDim)
        )
        .background {
          if hot {
            Circle()
              .fill(charging ? Color.MeetPR.gold300 : Color.MeetPR.gold200)
              .overlay { Circle().stroke(Color.MeetPR.gold500, lineWidth: charging ? 2 : 1) }
              .frame(width: 34, height: 34)
              .scaleEffect(charging && !reduceMotion ? 1.14 : 1)
              .animation(charging ? .linear(duration: 0.45) : nil, value: charging)
          }
        }
        .offset(y: 10)
        .frame(width: MeetPRSpacing.point40, height: MeetPRSpacing.point64)
        .contentShape(.rect)
    }
    .buttonStyle(PressScaleButtonStyle())
    .disabled(!active)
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

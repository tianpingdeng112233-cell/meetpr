import DesignSystem
import SwiftUI

extension EnvironmentValues {
  @Entry var weekOpenSets: [UUID: Int] = [:]
}

struct TrainingWeekCalendarRow: View {
  let cells: [TrainingSequenceCalendarCell]
  var drag = WeekDateDrag()
  let today: Date
  var isExample = false
  var editing: WeekDateEditing?
  var vacated: Set<Date> = []
  let onSelect: (UUID) -> Void
  let onSwipe: (Bool) -> Void

  var body: some View {
    TrainingWeekCalendarContent(
      cells: cells, today: today, isExample: isExample, editing: editing, vacated: vacated,
      onSelect: onSelect, onSwipe: onSwipe
    )
    .environment(drag)
    .sensoryFeedback(.impact(weight: .light), trigger: drag.feedback)
    .onDisappear {
      editing?.setPressing(false)
      drag.clear()
    }
  }

}

private struct TrainingWeekCalendarContent: View {
  let cells: [TrainingSequenceCalendarCell]
  let today: Date
  let isExample: Bool
  let editing: WeekDateEditing?
  let vacated: Set<Date>
  let onSelect: (UUID) -> Void
  let onSwipe: (Bool) -> Void
  @Environment(WeekDateDrag.self) private var drag

  var body: some View {
    ViewThatFits(in: .horizontal) {
      TrainingWeekCalendarCells(
        cells: cells, today: today, isExample: isExample, editing: editing, vacated: vacated,
        onSelect: onSelect
      )
      .contentShape(.rect)
      .simultaneousGesture(
        DragGesture(
          minimumDistance: MeetPRSpacing.point30, coordinateSpace: .named(WeekDateDrag.space)
        )
        .onEnded { value in
          guard abs(value.translation.width) > abs(value.translation.height) else { return }
          if editing != nil,
            cells.contains(where: { cell in
              guard let day = cell.trainingDay, day.state != .completed else { return false }
              return drag.frames[cell.date]?.contains(value.startLocation) == true
            })
          {
            return
          }
          onSwipe(value.translation.width < 0)
        }
      )
      TrainingWeekCalendarScroll(
        cells: cells, today: today, isExample: isExample, editing: editing, vacated: vacated,
        onSelect: onSelect)
    }
  }
}

private struct TrainingWeekCalendarScroll: View {
  let cells: [TrainingSequenceCalendarCell]
  let today: Date
  let isExample: Bool
  var editing: WeekDateEditing?
  var vacated: Set<Date> = []
  let onSelect: (UUID) -> Void
  @Environment(WeekDateDrag.self) private var drag
  @State private var scrollPosition: TrainingSequenceCalendarCell.Identity?

  var body: some View {
    ScrollView(.horizontal) {
      TrainingWeekCalendarCells(
        cells: cells, today: today, isExample: isExample, editing: editing, vacated: vacated,
        onSelect: onSelect)
    }
    .scrollIndicators(.hidden)
    .scrollDisabled(drag.source != nil)
    .scrollPosition(id: $scrollPosition, anchor: .center)
    .onChange(of: cells, initial: true) { _, cells in
      scrollPosition = cells.first { $0.trainingDay?.isSelected == true }?.id
    }
  }
}

private struct TrainingWeekCalendarCells: View {
  let cells: [TrainingSequenceCalendarCell]
  let today: Date
  let isExample: Bool
  var editing: WeekDateEditing?
  var vacated: Set<Date> = []
  let onSelect: (UUID) -> Void

  @Environment(WeekDateDrag.self) private var drag

  var body: some View {
    // Keep the original seven gesture hosts mounted. Only the contents underneath
    // their touch overlays change while the finger is on a neighbouring week.
    let shown = drag.monday.flatMap { editing?.page.cells(on: $0) }
    let preview = editing?.previewDates(for: drag) ?? []
    TrainingWeekCalendarLayout(weights: cells.map { _ in 1 }) {
      ForEach(cells) { origin in
        let weekday = PlanCalendarDayIdentity.utcCalendar.component(.weekday, from: origin.date)
        let cell = shown?[(weekday + 5) % 7] ?? origin
        ZStack {
          switch cell {
          case .training(let item):
            TrainingWeekDayCell(item: item, today: today, isExample: isExample) {
              onSelect(item.id)
            }
          case .rest(let date):
            TrainingWeekRestCell(
              date: date, today: today, original: vacated.contains(date),
              allowed: drag.targets.contains(date), preview: preview.contains(date))
          }
        }
        .opacity(
          drag.monday != nil && cell.date != drag.source && !drag.targets.contains(cell.date)
            && !preview.contains(cell.date) ? 0.45 : 1
        )
        .modifier(
          WeekDateCellInteraction(cell: origin, drag: drag, editing: editing, select: onSelect))
      }
    }
    .scrollTargetLayout()
  }
}

/// Measures the labels before distributing width, so long dates and Dynamic Type can scroll.
private struct TrainingWeekCalendarLayout: Layout {
  let weights: [CGFloat]
  private let spacing = MeetPRSpacing.space1

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
    let unit = zip(sizes, weights).map { $0.width / $1 }.max() ?? 0
    let minimumWidth = unit * weights.reduce(0, +) + spacing * CGFloat(max(0, sizes.count - 1))
    let proposedWidth = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? minimumWidth
    return CGSize(width: max(minimumWidth, proposedWidth), height: sizes.map(\.height).max() ?? 0)
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    let totalWeight = weights.reduce(0, +)
    guard totalWeight > 0 else { return }
    let gaps = spacing * CGFloat(max(0, subviews.count - 1))
    let unit = (bounds.width - gaps) / totalWeight
    var x = bounds.minX
    for (subview, weight) in zip(subviews, weights) {
      let width = unit * weight
      subview.place(
        at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
        proposal: ProposedViewSize(width: width, height: bounds.height))
      x += width + spacing
    }
  }
}

private struct TrainingWeekDayCell: View {
  @Environment(\.weekOpenSets) private var counts
  private var remaining: Int { isExample ? 0 : counts[item.id] ?? 0 }
  let item: TrainingSequenceDay
  let today: Date
  let isExample: Bool
  let onSelect: () -> Void
  @Environment(WeekDateDrag.self) private var drag
  @Environment(\.locale) private var locale
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let display = TrainingWeekCellPresentation(cell: .training(item), today: today, locale: locale)
    let lifted = drag.source == item.day.date
    Button(action: onSelect) {
      VStack(spacing: MeetPRSpacing.space2) {
        Text(display.weekday)
          .font(.MeetPR.mono(size: MeetPRFontMetrics.size11))
          .tracking(1)
          .foregroundStyle(
            item.isSelected && !isExample ? Color.MeetPR.goldText : Color.MeetPR.textSecondary)
        Text(String(PlanCalendarDayIdentity.utcCalendar.component(.day, from: item.day.date)))
          .font(.MeetPR.mono(size: MeetPRFontMetrics.size15, weight: .bold))
          .foregroundStyle(
            lifted
              ? Color.MeetPR.textDisabled
              : isExample
                ? Color.MeetPR.textPrimary
                : (colorScheme == .dark ? Color.MeetPR.bgBase : Color.MeetPR.gold900)
          )
          .frame(width: 36, height: 36)
          .background(
            lifted
              ? Color.clear
              : isExample
                ? Color.MeetPR.bgStack
                : (colorScheme == .dark ? Color.MeetPR.textPrimary : Color.MeetPR.gold200),
            in: .circle
          )
          .overlay {
            if (item.isSelected && !lifted) || drag.over == item.day.date {
              Circle().stroke(
                isExample ? Color.MeetPR.textMuted : Color.MeetPR.gold500, lineWidth: 2
              ).padding(-3)
            }
          }
          .overlay(alignment: .bottomTrailing) {
            if remaining > 0 {
              Text(String(remaining))
                .font(.MeetPR.mono(size: MeetPRFontMetrics.size11, weight: .bold))
                .foregroundStyle(Color.MeetPR.goldText)
                .padding(.horizontal, MeetPRSpacing.space1)
                .frame(minWidth: 18, minHeight: 18)
                .fixedSize()
                .background(Color.MeetPR.surfaceCard, in: .capsule)
                .overlay { Capsule().strokeBorder(Color.MeetPR.gold500, lineWidth: 1.5) }
                .offset(x: 3, y: 2)
            } else if item.state == .completed && !isExample {
              Image(systemName: "checkmark")
                .font(.MeetPR.system(size: MeetPRFontMetrics.size10, weight: .bold))
                .foregroundStyle(Color.MeetPR.inkOnCTAFill)
                .frame(width: 16, height: 16)
                .background(Color.MeetPR.success, in: .circle)
                .overlay { Circle().stroke(Color.MeetPR.bgBase, lineWidth: 2) }
                .offset(x: 3, y: 2)
            }
          }
      }
      .frame(minWidth: 36, minHeight: 64)
      .frame(maxWidth: .infinity)
      .contentShape(.rect)
    }
    .buttonStyle(PressScaleButtonStyle())
    .accessibilityLabel(
      display.accessibilityLabel
        + (item.day.coachDate.map {
          ", "
            + StudentStrings.replacing(
              .weekDatesOriginal, values: [WeekDateText.weekday($0, locale: locale)], locale: locale
            )
        } ?? "")
    )
    .accessibilityValue(
      remaining > 0
        ? StudentStrings.replacing(.openSets, values: [String(remaining)], locale: locale) : ""
    )
    .accessibilityAddTraits(item.isSelected ? .isSelected : [])
    .accessibilityIdentifier("training.day.\(item.id)")
  }
}

private struct TrainingWeekRestCell: View {
  let date: Date
  let today: Date
  let original: Bool
  let allowed: Bool
  let preview: Bool
  @Environment(WeekDateDrag.self) private var drag
  @Environment(\.locale) private var locale

  var body: some View {
    let hovered = drag.over == date
    let target = drag.source != nil && allowed
    let filled = hovered || preview
    let display = TrainingWeekCellPresentation(cell: .rest(date), today: today, locale: locale)
    VStack(spacing: MeetPRSpacing.space2) {
      Text(display.weekday)
        .font(.MeetPR.mono(size: MeetPRFontMetrics.size11)).tracking(1)
      Text(String(PlanCalendarDayIdentity.utcCalendar.component(.day, from: date)))
        .font(.MeetPR.mono(size: MeetPRFontMetrics.size15))
        .frame(width: 36, height: 36)
        .bold(filled)
        .foregroundStyle(filled ? Color.MeetPR.gold900 : Color.MeetPR.textMuted)
        .background(filled ? Color.MeetPR.gold200 : .clear, in: .circle)
        .overlay {
          if target || original {
            Circle().stroke(
              target ? Color.MeetPR.gold500.opacity(hovered ? 1 : 0.6) : Color.MeetPR.textGhost,
              lineWidth: hovered ? 2 : 1.5)
          }
        }
    }
    .frame(minWidth: 36, minHeight: 64)
    .frame(maxWidth: .infinity)
    .foregroundStyle(Color.MeetPR.textMuted)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(display.accessibilityLabel)
  }
}

import CoreModels
import DesignSystem
import SwiftUI

extension EnvironmentValues {
  @Entry var weekOpenSets: [UUID: Int] = [:]
}

struct TrainingWeekCalendarRow: View {
  let cells: [TrainingSequenceCalendarCell]
  let today: Date
  var isExample = false
  var editing: WeekDateEditing?
  var vacated: Set<Date> = []
  let onSelect: (UUID) -> Void
  let onSwipe: (Bool) -> Void

  var body: some View {
    ViewThatFits(in: .horizontal) {
      TrainingWeekCalendarCells(
        cells: cells, today: today, isExample: isExample, editing: editing, vacated: vacated,
        onSelect: onSelect
      )
      .contentShape(.rect)
      .simultaneousGesture(
        DragGesture(minimumDistance: MeetPRSpacing.point30)
          .onEnded { value in
            guard editing?.session.calendar == nil,
              abs(value.translation.width) > abs(value.translation.height)
            else { return }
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
  @State private var scrollPosition: TrainingSequenceCalendarCell.Identity?

  var body: some View {
    ScrollView(.horizontal) {
      TrainingWeekCalendarCells(
        cells: cells, today: today, isExample: isExample, editing: editing, vacated: vacated,
        onSelect: onSelect)
    }
    .scrollIndicators(.hidden)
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

  var body: some View {
    TrainingWeekCalendarLayout(weights: cells.map { _ in 1 }) {
      ForEach(cells) { cell in
        Group {
          switch cell {
          case .training(let item):
            TrainingWeekDayCell(item: item, today: today, isExample: isExample) {
              if editing?.session.calendar == nil { onSelect(item.id) }
            }
          case .rest(let date):
            TrainingWeekRestCell(date: date, today: today, original: vacated.contains(date))
          }
        }
        .modifier(WeekDateCellInteraction(date: cell.date, editing: editing))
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
  private var skip: DaySkip.Status? { isExample ? nil : item.day.skip?.status }

  private var skipValue: String? {
    if skip == .approved { return StudentStrings.localized(.skipApproved) }
    if skip == .pending {
      return StudentStrings.replacing(
        .skipPending, values: [StudentStrings.localized(.exerciseCoach)])
    }
    if skip == .declined { return StudentStrings.localized(.skipDeclined) }
    return nil
  }

  private var dateFill: Color {
    if skip == .approved { return Color.MeetPR.bgStack }
    if skip == .pending { return Color.MeetPR.surfaceCard }
    if isExample { return Color.MeetPR.bgStack }
    return colorScheme == .dark ? Color.MeetPR.textPrimary : Color.MeetPR.gold200
  }

  private var remaining: Int { isExample ? 0 : counts[item.id] ?? 0 }
  let item: TrainingSequenceDay
  let today: Date
  let isExample: Bool
  let onSelect: () -> Void
  @Environment(\.locale) private var locale
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let display = TrainingWeekCellPresentation(cell: .training(item), today: today, locale: locale)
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
            skip == .approved
              ? Color.MeetPR.textMuted
              : (isExample || skip == .pending
                ? Color.MeetPR.textPrimary
                : (colorScheme == .dark ? Color.MeetPR.bgBase : Color.MeetPR.gold900))
          )
          .frame(width: 36, height: 36)
          .background(dateFill, in: .circle)
          .overlay {
            if item.isSelected {
              Circle().stroke(
                isExample ? Color.MeetPR.textMuted : Color.MeetPR.gold500, lineWidth: 2
              ).padding(-3)
            }
          }
          .overlay {
            if skip == .pending { Circle().strokeBorder(Color.MeetPR.gold500, lineWidth: 1.5) }
          }
          .overlay(alignment: .bottomTrailing) {
            if skip == .approved || skip == .pending {
              Image(systemName: skip == .approved ? "forward.end" : "clock")
                .font(.MeetPR.system(size: 9, weight: .bold))
                .foregroundStyle(Color.MeetPR.inkOnCTAFill)
                .frame(width: 17, height: 17)
                .background(
                  skip == .approved ? Color.MeetPR.textMuted : Color.MeetPR.gold500, in: .circle
                )
                .overlay { Circle().stroke(Color.MeetPR.bgBase, lineWidth: 2) }
                .offset(x: 3, y: 3)
            } else if remaining > 0 {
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
      skipValue
        ?? (remaining > 0
          ? StudentStrings.replacing(.openSets, values: [String(remaining)], locale: locale) : "")
    )
    .accessibilityAddTraits(item.isSelected ? .isSelected : [])
    .accessibilityIdentifier("training.day.\(item.id)")
  }
}

private struct TrainingWeekRestCell: View {
  let date: Date
  let today: Date
  let original: Bool
  @Environment(\.locale) private var locale

  var body: some View {
    let display = TrainingWeekCellPresentation(cell: .rest(date), today: today, locale: locale)
    VStack(spacing: MeetPRSpacing.space2) {
      Text(display.weekday)
        .font(.MeetPR.mono(size: MeetPRFontMetrics.size11)).tracking(1)
      Text(String(PlanCalendarDayIdentity.utcCalendar.component(.day, from: date)))
        .font(.MeetPR.mono(size: MeetPRFontMetrics.size15))
        .frame(width: 36, height: 36)
        .overlay {
          if original {
            Circle().stroke(Color.MeetPR.textGhost, lineWidth: 1.5)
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

struct WeekDateEditing {
  let session: WeekDateSession
  let open: (Date) -> Void
}

struct WeekDateCellInteraction: ViewModifier {
  let date: Date
  let editing: WeekDateEditing?
  @GestureState private var pressing = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @ViewBuilder func body(content: Content) -> some View {
    if let editing {
      content.contentShape(.rect)
        .scaleEffect(pressing && !reduceMotion ? 1.12 : 1)
        .animation(pressing && !reduceMotion ? .easeOut(duration: 0.38) : nil, value: pressing)
        .simultaneousGesture(
          LongPressGesture(minimumDuration: 0.4, maximumDistance: 10)
            .updating($pressing) { value, state, _ in state = value }
            .onEnded { _ in editing.open(date) }
        )
        .onChange(of: pressing) { _, value in editing.session.setPressing(value) }
        .onDisappear { if pressing { editing.session.setPressing(false) } }
        .accessibilityAction(named: Text(StudentStrings.localized(.dateCalendarEdit))) {
          editing.open(date)
        }
    } else {
      content
    }
  }
}

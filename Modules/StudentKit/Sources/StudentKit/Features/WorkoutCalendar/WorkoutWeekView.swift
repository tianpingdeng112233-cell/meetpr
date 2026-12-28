import DesignSystem
import SwiftUI

struct WorkoutWeekView<Target: Hashable & Sendable>: View {
  let data: WorkoutCalendarData<Target>
  let week: WorkoutWeek
  let mode: WorkoutCalendarMode
  let onTap: (Target) -> Void
  var selected: Date?
  var select: ((Date) -> Void)?

  var body: some View {
    SevenDayLayout {
      ForEach(0..<7, id: \.self) { column in
        let index = column - week.leading
        if week.days.indices.contains(index) {
          let date = week.days[index]
          WorkoutDayView(
            day: data.days[date] ?? .init(entries: []), date: date, calendar: data.range.calendar,
            mode: mode, weekend: column > 4, today: data.today, selected: selected == date,
            onTap: onTap, select: select
          )
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .top)
        } else {
          Color.clear.frame(minWidth: 0, maxWidth: .infinity).frame(height: 1)
        }
      }
    }.padding(.horizontal, 4)
      .frame(minHeight: mode == .list ? 51 : (mode == .names ? 99 : 113), alignment: .top)
      .background(Color.MeetPR.surfaceCard)
      .overlay(alignment: .top) { Color.MeetPR.borderDefault.frame(height: 1) }
      .buttonStyle(.plain)
  }
}

private struct WorkoutDayView<Target: Hashable & Sendable>: View {
  typealias Day = WorkoutCalendarDay<Target>
  let day: Day
  let date: Date
  let calendar: Calendar
  let mode: WorkoutCalendarMode
  let weekend: Bool
  let today: Date
  let selected: Bool
  let onTap: (Target) -> Void
  let select: ((Date) -> Void)?

  private var compact: Bool { mode == .list }
  private var isGold: Bool { compact ? selected : date == today }
  private var numberColor: Color {
    if isGold { return .white }
    if date == today { return Color.MeetPR.goldText }
    if date > today && day.entries.isEmpty { return Color.MeetPR.textDisabled }
    return weekend ? Color.MeetPR.textMuted : Color.MeetPR.textPrimary
  }

  private var spoken: String {
    var format = Date.FormatStyle.dateTime.year().month().day().weekday(.wide)
    format.calendar = calendar
    format.timeZone = calendar.timeZone
    return ([date.formatted(format)] + day.entries.map(\.accessibilityLabel))
      .joined(separator: ", ")
  }

  var body: some View {
    VStack(spacing: compact ? 1 : 3) {
      Text(String(calendar.component(.day, from: date)))
        .font(.MeetPR.body(size: compact ? 15.5 : 17, weight: .semibold))
        .foregroundStyle(numberColor)
        .frame(width: compact ? 28 : 32, height: compact ? 28 : 32)
        .background(isGold ? Color.MeetPR.gold500 : .clear, in: .circle)
        .overlay {
          if compact && date == today && !selected {
            Circle().strokeBorder(Color.MeetPR.gold500, lineWidth: 1.6)
          }
        }.padding(.bottom, compact ? 0 : 2)
        .accessibilityHidden(true).allowsHitTesting(false)
      ForEach(day.entries.indices.prefix(compact ? 1 : day.entries.count), id: \.self) { index in
        entry(day.entries[index])
      }
    }
    .padding(.horizontal, 1).padding(.top, compact ? 3 : 8)
    .padding(.bottom, compact ? 4 : (mode == .names ? 8 : 12))
    .frame(
      minWidth: 0, maxWidth: .infinity, minHeight: compact ? 51 : 98,
      maxHeight: .infinity, alignment: .top
    )
    .background {
      if let select {
        Button {
          select(date)
        } label: {
          Color.clear.contentShape(.rect)
        }
        .accessibilityLabel(spoken).accessibilityAddTraits(selected ? .isSelected : [])
      } else if let target = day.target {
        Button {
          onTap(target)
        } label: {
          Color.clear.contentShape(.rect)
        }
        .accessibilityLabel(spoken)
      } else {
        Color.clear.accessibilityElement().accessibilityLabel(spoken)
      }
    }
    .accessibilityElement(children: .contain)
  }

  @ViewBuilder private func entry(_ entry: Day.Entry) -> some View {
    switch entry {
    case .jump(let text, let target, _):
      item(target, spoken: entry.accessibilityLabel) {
        HStack(spacing: 1) {
          Image(systemName: "arrow.turn.down.right").imageScale(.small)
          Text(text)
        }.font(.MeetPR.body(size: compact ? 10 : 11, weight: .medium))
          .lineLimit(1).minimumScaleFactor(0.7)
          .foregroundStyle(Color.MeetPR.textMuted).frame(
            maxWidth: .infinity, minHeight: compact ? 13 : 20)
      }
    case .label(let text, let style, let moves, let target, _):
      item(target, spoken: entry.accessibilityLabel) {
        // Up to five characters stay on one line. The label shrinks a little to fit them.
        let short = text.workoutLabelUnits <= 5
        Text(text).font(.MeetPR.body(size: 11.5, weight: .semibold)).tracking(-0.1)
          .foregroundStyle(ink(style)).lineLimit(compact || short ? 1 : 2)
          .minimumScaleFactor(short ? 0.6 : 0.8).multilineTextAlignment(.center)
          .padding(.vertical, compact ? 0 : 3)
          .frame(maxWidth: .infinity, minHeight: compact ? 13 : 20)
          .background(
            !compact && style == .filled ? Color.MeetPR.workoutLabel : .clear,
            in: .rect(cornerRadius: 6)
          )
          .overlay {
            if !compact && style != .filled {
              RoundedRectangle(cornerRadius: 6)
                .strokeBorder(
                  style == .green ? Color.MeetPR.success : Color.MeetPR.workoutOutline,
                  lineWidth: 1.2)
            }
          }
      }
      if mode == .moves || mode == .detail {
        ForEach(moves.indices, id: \.self) { index in
          let move = moves[index]
          Button {
            onTap(move.target ?? target)
          } label: {
            moveLabel(move, outline: style == .outline)
          }
        }
      }
    }
  }

  @ViewBuilder private func item<Content: View>(
    _ target: Target, spoken: String,
    @ViewBuilder content: () -> Content
  ) -> some View {
    if compact {
      content().allowsHitTesting(false).accessibilityHidden(true)
    } else {
      Button {
        onTap(target)
      } label: {
        content().contentShape(.rect)
      }.accessibilityLabel(spoken)
    }
  }

  private func ink(_ style: Day.Style) -> Color {
    switch style {
    case .filled: Color.MeetPR.workoutLabelText
    case .outline: Color.MeetPR.textMuted
    case .green: Color.MeetPR.success
    }
  }

  private func moveLabel(_ move: Day.Move, outline: Bool) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(move.name).tracking(-0.2).lineLimit(2)
      if mode == .detail {
        ForEach(move.segments.indices.prefix(3), id: \.self) { index in
          let segment = move.segments[index]
          let suffix = index == 2 && move.segments.count > 3 ? "…" : ""
          let reps = Text(segment.setsAndReps).foregroundStyle(Color.MeetPR.textSecondary)
          Text(
            "\(reps) \(Text(segment.weight + suffix).bold())"
          )
          .tracking(-0.4).lineLimit(2).minimumScaleFactor(0.8)
        }
      }
    }.font(.MeetPR.body(size: 10.5, weight: .medium))
      .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
      .foregroundStyle(outline ? Color.MeetPR.textMuted : Color.MeetPR.textPrimary)
      .padding(.horizontal, 2).padding(.vertical, 3)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(outline ? .clear : Color.MeetPR.workoutMove, in: .rect(cornerRadius: 5))
      .overlay {
        if outline { RoundedRectangle(cornerRadius: 5).strokeBorder(Color.MeetPR.borderDefault) }
      }
  }
}

/// Propose the same width and the tallest intrinsic height to every cell. This also
/// extends the background button through blank space beside a longer workout.
private struct SevenDayLayout: Layout {
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let width = proposal.width ?? 350
    let column = ProposedViewSize(width: width / 7, height: nil)
    let height = subviews.map { $0.sizeThatFits(column).height }.max() ?? 0
    return CGSize(width: width, height: height)
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
    cache: inout ()
  ) {
    let width = bounds.width / 7
    for (column, view) in subviews.enumerated() {
      view.place(
        at: CGPoint(x: bounds.minX + CGFloat(column) * width, y: bounds.minY),
        proposal: ProposedViewSize(width: width, height: bounds.height))
    }
  }
}

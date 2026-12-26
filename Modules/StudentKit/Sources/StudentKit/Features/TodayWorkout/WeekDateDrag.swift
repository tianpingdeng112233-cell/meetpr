import CoreModels
import DesignSystem
import SwiftUI

struct WeekDateEditing {
  let page: TrainingSequencePage
  let window: TrainingDateWindow
  let move: (UUID, Date) -> Void
  let setPressing: (Bool) -> Void
  let blocked: () -> Void

  var hasMovableDay: Bool {
    page.calendarCells.contains { cell in
      guard let day = cell.trainingDay, day.state != .completed else { return false }
      return !page.dropDates(for: day.id, window: window).isEmpty
    }
  }

  @MainActor func previewDates(for drag: WeekDateDrag) -> Set<Date> {
    guard let source = drag.source, let target = drag.over,
      let day = page.days.first(where: { $0.day.date == source }),
      case .move(let moves) = page.placement(of: day.id, to: target, window: window)
    else { return [] }
    return Set(moves.values)
  }
}

@MainActor @Observable
final class WeekDateDrag {
  nonisolated static let space = "training.week.date.drag"
  var frames: [Date: CGRect] = [:]
  var size = CGSize.zero
  private(set) var source: Date?
  private(set) var monday: Date?
  private(set) var targets: Set<Date> = []
  private(set) var point = CGPoint.zero
  private(set) var over: Date?
  private(set) var feedback = 0
  private(set) var returning = false
  private(set) var charging: Int?
  private var liftedAt = Date.distantPast
  private var locked = false
  private var candidate: Date?
  private var onRightEdge = false
  private var dwell: Task<Void, Never>?

  func lift(source: Date, targets: [Date], at time: Date = .now) {
    clear()
    liftedAt = time
    self.source = source
    monday = TrainingSequenceLayout.monday(containing: source)
    self.targets = Set(targets)
    feedback += 1
  }

  func canTurn(_ direction: Int) -> Bool {
    guard let source, let monday, !returning else { return false }
    let next = TrainingSequenceLayout.adding(days: 7 * direction, to: monday)
    return next == TrainingSequenceLayout.monday(containing: source)
      || targets.contains { TrainingSequenceLayout.monday(containing: $0) == next }
  }

  func track(_ location: CGPoint, strip: CGSize) {
    guard let monday, strip.width > 80 else { return }
    point = CGPoint(
      x: min(strip.width - 20, max(20, location.x)), y: min(23, max(-6, location.y - 46)))
    let edge = location.x < 40 ? -1 : (location.x > strip.width - 40 ? 1 : 0)
    if edge == 0 { locked = false }
    charge(!locked && edge != 0 && canTurn(edge) ? edge : nil)
    onRightEdge = edge == 1
    guard edge == 0 else {
      candidate = nil
      over = nil
      return
    }
    let index = slot(at: location.x, width: strip.width)
    let date = TrainingSequenceLayout.adding(days: index, to: monday)
    candidate = date
    over = targets.contains(date) ? date : nil
  }

  private func slot(at x: CGFloat, width: CGFloat) -> Int {
    // In the large-type scroller the seven slots need not fill the viewport.
    if let source, !frames.isEmpty {
      let home = TrainingSequenceLayout.monday(containing: source)
      for index in 0..<7 {
        let date = TrainingSequenceLayout.adding(days: index, to: home)
        if let frame = frames[date], (frame.minX - 2...frame.maxX + 2).contains(x) {
          return index
        }
      }
    }
    return min(Int((x - 40) * 7 / (width - 80)), 6)
  }

  func blockedByNextPlan(item: TrainingSequenceDay, editing: WeekDateEditing) -> Bool {
    if let candidate {
      return editing.page.placement(of: item.id, to: candidate, window: editing.window)
        == .beyondPlan
    }
    guard onRightEdge, !locked, let monday, let end = editing.window.end else { return false }
    return monday == TrainingSequenceLayout.monday(containing: item.day.date)
      && TrainingSequenceLayout.adding(days: 7, to: monday) > end
  }

  private func charge(_ direction: Int?) {
    guard charging != direction else { return }
    dwell?.cancel()
    charging = direction
    guard let direction else { return }
    dwell = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
      guard let self, let monday, !Task.isCancelled else { return }
      self.monday = TrainingSequenceLayout.adding(days: 7 * direction, to: monday)
      locked = true
      charging = nil
      feedback += 1
    }
  }

  func update(_ value: DragGesture.Value, item: TrainingSequenceDay, editing: WeekDateEditing) {
    editing.setPressing(true)
    guard
      (source != nil && !returning) || hypot(value.translation.width, value.translation.height) > 6
    else { return }
    if source == nil || returning {
      lift(
        source: item.day.date,
        targets: editing.page.dropDates(for: item.id, window: editing.window),
        at: value.time
      )
    }
    track(value.location, strip: size)
  }

  func finish(
    at time: Date, translation: CGSize, item: TrainingSequenceDay, editing: WeekDateEditing,
    select: () -> Void
  ) {
    editing.setPressing(false)
    guard source != nil, !returning else {
      select()
      return
    }
    let quickVerticalSwipe =
      time < liftedAt.addingTimeInterval(0.3) && abs(translation.height) > abs(translation.width)
    if quickVerticalSwipe {
      over = nil
    } else if let over {
      clear()
      editing.move(item.id, over)
      return
    } else if blockedByNextPlan(item: item, editing: editing) {
      editing.blocked()
    }
    if let frame = frames[item.day.date] {
      charge(nil)
      monday = nil
      returning = true
      withAnimation(.easeOut(duration: 0.18)) {
        point = CGPoint(x: frame.midX, y: frame.maxY - 20)
      } completion: {
        if self.returning { self.clear() }
      }
    } else {
      clear()
    }
  }

  func clear() {
    charge(nil)
    locked = false
    candidate = nil
    onRightEdge = false
    targets = []
    monday = nil
    returning = false
    source = nil
    over = nil
  }
}

struct WeekDateTouch: View {
  let item: TrainingSequenceDay
  let drag: WeekDateDrag
  let editing: WeekDateEditing
  let select: () -> Void
  @GestureState private var pressing = false

  var body: some View {
    Color.clear
      .contentShape(.rect)
      .accessibilityHidden(true)
      .highPriorityGesture(
        DragGesture(minimumDistance: 0, coordinateSpace: .named(WeekDateDrag.space))
          .updating($pressing) { _, active, _ in active = true }
          .onChanged { value in
            drag.update(value, item: item, editing: editing)
          }
          .onEnded { value in
            drag.update(value, item: item, editing: editing)
            drag.finish(
              at: value.time, translation: value.translation, item: item, editing: editing,
              select: select)
          }
      )
      .onChange(of: pressing) { _, active in
        if !active {
          editing.setPressing(false)
          if !drag.returning { drag.clear() }
        }
      }
  }
}

struct WeekDateCellInteraction: ViewModifier {
  let cell: TrainingSequenceCalendarCell
  let drag: WeekDateDrag
  let editing: WeekDateEditing?
  let select: (UUID) -> Void
  @Environment(\.locale) private var locale
  @State private var shake = 0
  @GestureState private var holding = false

  @ViewBuilder func body(content: Content) -> some View {
    if let editing {
      let measured = content.onGeometryChange(for: CGRect.self) {
        $0.frame(in: .named(WeekDateDrag.space))
      } action: { frame in
        drag.frames[cell.date] = frame
      }
      if let item = cell.trainingDay, item.state != .completed {
        measured
          .overlay {
            WeekDateTouch(item: item, drag: drag, editing: editing) { select(item.id) }
          }
          .accessibilityActions {
            let dates = editing.page.dropDates(for: item.id, window: editing.window)
            ForEach(dates, id: \.self) { date in
              Button(
                StudentStrings.replacing(
                  .weekDatesMove, values: [WeekDateText.label(date, locale: locale)], locale: locale
                )
              ) {
                editing.move(item.id, date)
              }
            }
          }
      } else {
        measured
          .contentShape(.rect)
          .simultaneousGesture(
            DragGesture(minimumDistance: 0)
              .updating($holding) { _, active, _ in active = true }
          )
          .onChange(of: holding) { _, active in editing.setPressing(active) }
          .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.22, maximumDistance: 6)
              .onEnded { _ in if cell.trainingDay != nil { shake += 1 } }
          )
          .keyframeAnimator(initialValue: CGFloat.zero, trigger: shake) { view, offset in
            view.offset(x: offset)
          } keyframes: { _ in
            LinearKeyframe(-4, duration: 0.07)
            LinearKeyframe(4, duration: 0.14)
            LinearKeyframe(0, duration: 0.07)
          }
      }
    } else {
      content
    }
  }
}

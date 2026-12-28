import DesignSystem
import SwiftUI

struct WorkoutMonthScroll<Target: Hashable & Sendable>: View {
  let data: WorkoutCalendarData<Target>
  @Binding var mode: WorkoutCalendarMode
  @Binding var month: Date
  @Binding var showToday: Bool
  let jump: WorkoutCalendarJump
  let onTap: (Target) -> Void
  #if !os(iOS)
    @State private var scrollWeek: Date?
  #endif
  @Environment(\.accessibilityReduceMotion) var reduceMotion

  var body: some View {
    #if os(iOS)
      WorkoutWeekTable(content: self)
        .background(Color.MeetPR.surfaceCard)
    #else
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(data.weeks) { week in
            row(week, mode: mode, onTap: onTap).id(week.id)
              .onAppear { if week.id == data.todayWeek { showToday = false } }
              .onDisappear { if week.id == data.todayWeek { showToday = true } }
          }
        }.scrollTargetLayout()
      }.scrollPosition(id: $scrollWeek, anchor: .top)
        .onChange(of: jump, initial: true) { scrollWeek = jump.month }
        .onChange(of: scrollWeek) {
          if let scrollWeek { month = data.range.month(of: scrollWeek) }
        }
    #endif
  }

  func headerHeight(_ week: WorkoutWeek) -> CGFloat {
    data.range.calendar.component(.day, from: week.id) == 1 ? 48 : 0
  }

  func row(
    _ week: WorkoutWeek, mode: WorkoutCalendarMode, onTap: @escaping (Target) -> Void
  ) -> some View {
    let calendar = data.range.calendar
    let year =
      calendar.component(.month, from: week.id) == 1 || week.id == data.range.bounds.lowerBound
    return VStack(spacing: 0) {
      if headerHeight(week) > 0 {
        Text(calendar.workoutTitle(week.id, year: year))
          .font(.MeetPR.display(size: 21)).foregroundStyle(Color.MeetPR.textPrimary)
          .padding(.leading, 16).padding(.bottom, 6)
          .frame(maxWidth: .infinity, minHeight: 48, alignment: .bottomLeading)
      }
      WorkoutWeekView(data: data, week: week, mode: mode, onTap: onTap)
    }.background(Color.MeetPR.surfaceCard).calendarTypeSize()
  }
}

extension View {
  /// Seven columns share the width, so larger text would only cut dates and names off.
  func calendarTypeSize() -> some View {
    dynamicTypeSize(...DynamicTypeSize.xxLarge)
  }
}

#if os(iOS)
  import UIKit

  private final class WorkoutTable: UITableView {
    var afterLayout: (() -> Void)?

    override func layoutSubviews() {
      super.layoutSubviews()
      afterLayout?()
    }
  }

  /// Each self-sizing cell owns one week. Only visible cells are hosted, even across years.
  private struct WorkoutWeekTable<Target: Hashable & Sendable>: UIViewRepresentable {
    let content: WorkoutMonthScroll<Target>

    func makeCoordinator() -> Coordinator { Coordinator(content) }

    func makeUIView(context: Context) -> UITableView {
      let table = WorkoutTable(frame: .zero, style: .plain)
      let coordinator = context.coordinator
      table.backgroundColor = .clear
      table.separatorStyle = .none
      table.contentInsetAdjustmentBehavior = .never
      table.showsVerticalScrollIndicator = false
      table.estimatedRowHeight = 128
      table.rowHeight = UITableView.automaticDimension
      table.register(UITableViewCell.self, forCellReuseIdentifier: "week")
      table.delegate = coordinator
      table.dataSource = coordinator
      table.panGestureRecognizer.maximumNumberOfTouches = 1
      let pinch = UIPinchGestureRecognizer(
        target: coordinator, action: #selector(Coordinator.pinch(_:)))
      pinch.delegate = coordinator
      table.addGestureRecognizer(pinch)
      coordinator.table = table
      table.afterLayout = { [weak coordinator] in coordinator?.keepOpening() }
      return table
    }

    func updateUIView(_ table: UITableView, context: Context) {
      context.coordinator.update(content)
    }

    @MainActor
    final class Coordinator: NSObject, UITableViewDataSource, UITableViewDelegate,
      UIGestureRecognizerDelegate
    {
      weak var table: UITableView?
      private var content: WorkoutMonthScroll<Target>
      private var renderedMode: WorkoutCalendarMode
      private var jumpID: UUID?
      private var pinchAnchor: WorkoutViewport.Anchor?
      private var updating = false
      private var pending: Task<Void, Never>?
      /// Work owed by an update that a newer one replaced before it ran. Fresh data often lands
      /// right after the calendar opens, and must not swallow the jump to this month.
      private var owedJump = false
      private var owedReload = false
      /// The month just opened, until the student moves the calendar. The tab bar leaves after the
      /// first layout and estimated heights keep changing, and both would push it off its place.
      private var opening: Date?
      private var openedLayout: [CGSize] = []
      /// Both fingers rest on SwiftUI buttons. Lifting them after a pinch is not a tap.
      private var pinching = false

      init(_ content: WorkoutMonthScroll<Target>) {
        self.content = content
        renderedMode = content.mode
      }

      func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        content.data.weeks.count
      }

      func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath)
        -> UITableViewCell
      {
        let cell = tableView.dequeueReusableCell(withIdentifier: "week", for: indexPath)
        let week = content.data.weeks[indexPath.row]
        cell.selectionStyle = .none
        cell.contentConfiguration = UIHostingConfiguration { [content, renderedMode, weak self] in
          content.row(week, mode: renderedMode) { target in
            if self?.pinching != true { content.onTap(target) }
          }
        }.margins(.all, 0)
        return cell
      }

      private func viewport(_ table: UITableView) -> WorkoutViewport {
        var frames = [Date: ClosedRange<CGFloat>]()
        for path in table.indexPathsForVisibleRows ?? [] {
          guard content.data.weeks.indices.contains(path.row) else { continue }
          let week = content.data.weeks[path.row]
          let rect = table.rectForRow(at: path).offsetBy(dx: 0, dy: -table.contentOffset.y)
          frames[week.id] = min(rect.maxY, rect.minY + content.headerHeight(week))...rect.maxY
        }
        return WorkoutViewport(weeks: frames, height: table.bounds.height)
      }

      /// The buttons inside each week and the table's pan also claim these touches.
      func gestureRecognizer(
        _ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
      ) -> Bool { true }

      @objc func pinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
          pinching = true
          opening = nil
          // Drop a pan that started with the first finger, or the list scrolls while it zooms.
          table?.panGestureRecognizer.isEnabled = false
          table?.panGestureRecognizer.isEnabled = true
        case .ended, .cancelled, .failed:
          // A button reports its tap in the same event, so clear the flag one turn later.
          Task { @MainActor [weak self] in self?.pinching = false }
        default: break
        }
        guard let table, gesture.state == .changed, gesture.numberOfTouches == 2, !updating else {
          return
        }
        let next = renderedMode.pinch(gesture.scale)
        guard next != renderedMode else { return }
        let y = gesture.location(in: table).y - table.bounds.minY
        pinchAnchor = viewport(table).anchor(at: y)
        gesture.scale = 1
        content.mode = next
      }

      func update(_ next: WorkoutMonthScroll<Target>) {
        guard let table else { return }
        let changed = renderedMode != next.mode
        let refresh = next.data != content.data
        let jump =
          owedJump || next.jump.id != jumpID || (refresh && !changed && opening != nil)
        let anchor =
          pinchAnchor ?? viewport(table).anchor(at: table.bounds.midY - table.bounds.minY)
        guard changed || refresh || jump else {
          content = next
          return
        }
        renderedMode = next.mode
        jumpID = next.jump.id
        owedJump = jump
        owedReload = !refresh && (owedReload || changed)
        pinchAnchor = nil
        updating = true
        pending?.cancel()
        content = next
        if refresh { table.reloadData() }
        pending = Task { @MainActor [weak self, weak table] in
          guard let self, let table, !Task.isCancelled else { return }
          table.layoutIfNeeded()
          let reload = self.owedReload
          self.owedReload = false
          self.owedJump = false
          let apply = {
            if reload { table.reloadData() }
            table.layoutIfNeeded()
            if !jump, let anchor, let path = self.path(for: anchor.week) {
              self.opening = nil
              self.place(table, path, at: anchor.top)
            } else {
              let month = jump ? next.jump.month : next.month
              self.opening = month
              self.open(table, month: month)
              self.openedLayout = [table.bounds.size, table.contentSize]
            }
          }
          if changed && !next.reduceMotion {
            UIView.animate(
              withDuration: 0.28, delay: 0, options: [.curveEaseOut, .beginFromCurrentState],
              animations: apply)
          } else {
            UIView.performWithoutAnimation(apply)
          }
          self.updating = false
          self.scrollViewDidScroll(table)
        }
      }

      func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        opening = nil
      }

      func keepOpening() {
        guard let table, let opening, !updating,
          openedLayout != [table.bounds.size, table.contentSize]
        else { return }
        updating = true
        UIView.performWithoutAnimation { open(table, month: opening) }
        openedLayout = [table.bounds.size, table.contentSize]
        updating = false
      }

      private func path(for week: Date) -> IndexPath? {
        content.data.weeks.firstIndex { $0.id == week }.map { IndexPath(row: $0, section: 0) }
      }

      private func open(_ table: UITableView, month: Date) {
        guard let start = path(for: month) else { return }
        // Leave enough room to align even the final, short month at the top.
        table.contentInset.bottom = table.bounds.height
        place(table, start, at: 0)
        if let last = path(for: content.data.range.bounds.upperBound) {
          let firstTop = table.rectForRow(at: last).minY + 48
          let remaining = table.contentSize.height - firstTop
          table.contentInset.bottom = max(70, table.bounds.height - remaining)
        }
        guard month == content.data.initialMonth, let today = content.data.todayWeek,
          let target = path(for: today)
        else { return }
        if viewport(table).showToday(week: today) {
          place(table, target, at: 0)
        } else if renderedMode != .names, let frame = viewport(table).weeks[today],
          frame.upperBound > table.bounds.height - 20
        {
          place(
            table, target,
            at: max(0, table.bounds.height - (frame.upperBound - frame.lowerBound) - 20))
        }
      }

      private func place(_ table: UITableView, _ path: IndexPath, at top: CGFloat) {
        if table.cellForRow(at: path) == nil {
          table.scrollToRow(at: path, at: .top, animated: false)
          table.layoutIfNeeded()
        }
        // Estimated heights are replaced as neighboring weeks come on screen. Re-read
        // actual frames after layout, never multiply a row index by an average height.
        let week = content.data.weeks[path.row]
        let anchor = WorkoutViewport.Anchor(week: week.id, top: top)
        // Tall detail rows replace several estimates per pass, so keep going until it settles.
        for _ in 0..<24 {
          let current = table.contentOffset.y
          let newTop = table.rectForRow(at: path).minY + content.headerHeight(week) - current
          let y = max(0, anchor.offset(afterLayoutAt: newTop, currentOffset: current))
          if abs(y - current) < 0.5 { break }
          table.setContentOffset(CGPoint(x: 0, y: y), animated: false)
          table.layoutIfNeeded()
        }
      }

      func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard let table, !updating, jumpID != nil else { return }
        let visible = viewport(table)
        guard let week = visible.anchor(at: visible.height * 0.3)?.week else { return }
        let month = content.data.range.month(of: week)
        let show = content.data.todayWeek.map { visible.showToday(week: $0) } ?? false
        if month != content.month { content.month = month }
        if show != content.showToday { content.showToday = show }
      }
    }
  }
#endif

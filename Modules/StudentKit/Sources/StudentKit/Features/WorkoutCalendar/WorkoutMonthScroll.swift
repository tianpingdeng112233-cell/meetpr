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
            row(week, mode: mode).id(week.id)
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

  func row(_ week: WorkoutWeek, mode: WorkoutCalendarMode) -> some View {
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
    }.background(Color.MeetPR.surfaceCard)
  }
}

#if os(iOS)
  import UIKit

  /// Each self-sizing cell owns one week. Only visible cells are hosted, even across years.
  private struct WorkoutWeekTable<Target: Hashable & Sendable>: UIViewRepresentable {
    let content: WorkoutMonthScroll<Target>

    func makeCoordinator() -> Coordinator { Coordinator(content) }

    func makeUIView(context: Context) -> UITableView {
      let table = UITableView(frame: .zero, style: .plain)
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
      table.addGestureRecognizer(
        UIPinchGestureRecognizer(
          target: coordinator,
          action: #selector(Coordinator.pinch(_:))))
      coordinator.table = table
      return table
    }

    func updateUIView(_ table: UITableView, context: Context) {
      context.coordinator.update(content)
    }

    @MainActor
    final class Coordinator: NSObject, UITableViewDataSource, UITableViewDelegate {
      weak var table: UITableView?
      private var content: WorkoutMonthScroll<Target>
      private var renderedMode: WorkoutCalendarMode
      private var jumpID: UUID?
      private var pinchAnchor: WorkoutViewport.Anchor?
      private var updating = false
      private var pending: Task<Void, Never>?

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
        cell.contentConfiguration = UIHostingConfiguration { [content, renderedMode] in
          content.row(week, mode: renderedMode)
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

      @objc func pinch(_ gesture: UIPinchGestureRecognizer) {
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
        let jump = next.jump.id != jumpID
        let anchor =
          pinchAnchor ?? viewport(table).anchor(at: table.bounds.midY - table.bounds.minY)
        guard changed || refresh || jump else {
          content = next
          return
        }
        renderedMode = next.mode
        jumpID = next.jump.id
        pinchAnchor = nil
        updating = true
        pending?.cancel()
        content = next
        if refresh { table.reloadData() }
        pending = Task { @MainActor [weak self, weak table] in
          guard let self, let table, !Task.isCancelled else { return }
          table.layoutIfNeeded()
          let apply = {
            if changed && !refresh { table.reloadData() }
            table.layoutIfNeeded()
            if !jump, let anchor, let path = self.path(for: anchor.week) {
              self.place(table, path, at: anchor.top)
            } else {
              self.open(table, month: jump ? next.jump.month : next.month)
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
        for _ in 0..<3 {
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

import DesignSystem
import SwiftUI

enum SelfCalendarAction: Hashable, Sendable {
  case start, resume
  case log(String)
  case detail(String)
}

extension SelfLedger {
  typealias CalendarDay = WorkoutCalendarDay<SelfCalendarAction>

  func calendar(today: String) -> WorkoutCalendarData<SelfCalendarAction> {
    let gregorian = Calendar(identifier: .gregorian)
    let date = SelfClock.date(today)
    let next = gregorian.date(byAdding: .month, value: 1, to: date) ?? date
    let sessions = history.reversed() + [active].compactMap { $0 }
    let grouped = Dictionary(grouping: sessions, by: \.day)
    let first = min(date, grouped.keys.min().map { SelfClock.date($0) } ?? date)
    var days: [Date: CalendarDay] = [:]
    let range = WorkoutCalendarRange(first...next, calendar: gregorian)
    var cursor = range.bounds.lowerBound
    while cursor <= date {
      let key = SelfClock.key(cursor)
      let entries = (grouped[key] ?? []).map { workout in
        let live = workout.id == activeID
        let moves = workout.exercises.map { move in
          CalendarDay.Move(name: label(move.id), segments: segments(move))
        }
        return CalendarDay.Entry.label(
          title(workout), style: live ? .green : .filled,
          moves: moves, target: live ? .resume : .detail(key))
      }
      let target: SelfCalendarAction?
      if key == active?.day || (key == today && active != nil) {
        target = .resume
      } else if !entries.isEmpty {
        target = .detail(key)
      } else if key == today {
        target = .start
      } else {
        target = active?.checked.isEmpty == false ? nil : .log(key)
      }
      days[cursor] = CalendarDay(entries: entries, target: target)
      guard let following = gregorian.date(byAdding: .day, value: 1, to: cursor) else { break }
      cursor = following
    }
    return WorkoutCalendarData(range: first...next, days: days, today: date, calendar: gregorian)
  }

  private func segments(_ move: SelfMove) -> [CalendarDay.Segment] {
    let rows = move.working
    guard let first = rows.first else { return [] }
    let same = rows.allSatisfy { $0.reps == first.reps && $0.weight == first.weight }
    let reps =
      same
      ? String(rows.count) + "×" + String(first.reps ?? 0)
      : selfText("history.setsShort", ["n": String(rows.count)])
    let weight = (move.top ?? first).weight.map(selfNumber) ?? selfText("workout.bodyweight")
    return [.init(setsAndReps: reps, weight: weight)]
  }
}

struct SelfCalendarList: View {
  let store: SelfTrainStore
  let day: String
  var open: (SelfWorkout) -> Void = { _ in }

  var body: some View {
    let today = SelfClock.day(.now)
    let finished = store.ledger.history.filter { $0.day == day }
    let active = store.active.flatMap { $0.day == day ? $0 : nil }
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        Text(SelfClock.date(day), format: .dateTime.month().day().weekday())
          .font(.subheadline).foregroundStyle(Color.MeetPR.textSecondary)
        if finished.isEmpty && active == nil {
          let allowed = day < today ? store.canStart : day == today
          SelfEmpty(
            title: selfText("history.noneThatDay"),
            action: allowed ? emptyTitle(today) : nil,
            perform: {
              if day == today && store.active != nil {
                store.enqueue { await store.returnToWorkout() }
              } else {
                store.picker = day == today ? .start : .backfill(day)
              }
            })
        }
        ForEach(finished.reversed()) { workout in
          SelfCalendarWorkout(
            store: store, workout: workout, last: finished.first?.id == workout.id,
            open: { open(workout) })
        }
        if let active {
          SelfCalendarWorkout(
            store: store, workout: active, last: false,
            open: { store.enqueue { await store.returnToWorkout() } })
        }
      }.padding(18)
    }
  }

  private func emptyTitle(_ today: String) -> String {
    if day < today { return selfText("history.logDay") }
    return selfText(store.active == nil ? "history.start" : "home.back")
  }
}

private struct SelfCalendarWorkout: View {
  let store: SelfTrainStore
  let workout: SelfWorkout
  let last: Bool
  let open: () -> Void
  @State private var watching: SelfVideoPlaylist?

  var body: some View {
    let live = workout.id == store.active?.id
    let resume = workout.day == SelfClock.day(.now) && !workout.coached
    SelfFlexibleRow {
      Button(action: open) {
        VStack(alignment: .leading, spacing: 4) {
          Text(store.ledger.title(workout)).font(.title3.bold())
          Text(live ? selfText("home.live") : workout.historySummary)
            .font(.footnote).foregroundStyle(Color.MeetPR.textSecondary)
        }
      }
      Spacer(minLength: 0)
      if live || (last && store.canStart) {
        Button {
          if live {
            store.enqueue { await store.returnToWorkout() }
          } else if resume {
            store.enqueue { await store.reopen(workout) }
          } else {
            store.enqueue { await store.repeatLast(workout) }
          }
        } label: {
          Text(selfText(live ? "home.back" : resume ? "history.resume" : "history.again"))
            .font(.subheadline.bold()).padding(.horizontal, 18).frame(minHeight: 44).selfAction()
        }
      }
    }
    .selfPage(item: $watching) { SelfVideoPage(store: store, playlist: $0) }
    ForEach(workout.exercises.filter { $0.sets.contains { !$0.warmup } }) { move in
      Divider()
      Text(store.ledger.label(move.id)).font(.headline)
      SelfSetCards(move: move) { row in
        watching = SelfVideoPlaylist(workout, selected: row.id)
      }
    }
  }
}

struct SelfSetCards: View {
  let move: SelfMove
  let watch: (SelfSet) -> Void

  var body: some View {
    SelfSetFlow {
      ForEach(move.sets.filter { !$0.warmup }) { row in
        if row.filmed {
          Button {
            watch(row)
          } label: {
            SelfSetCard(row: row)
              .overlay {
                RoundedRectangle(cornerRadius: 8)
                  .strokeBorder(Color.MeetPR.success.opacity(0.55), lineWidth: 1)
              }
          }.buttonStyle(.plain)
            .accessibilityLabel(move.watchLabel(row))
        } else {
          SelfSetCard(row: row)
        }
      }
    }
  }
}

private struct SelfSetCard: View {
  let row: SelfSet

  var body: some View {
    let weight = row.weight.map(selfNumber) ?? "—"
    let reps = row.reps.map(String.init) ?? "—"
    HStack(spacing: 4) {
      if row.failed { Image(systemName: "xmark") }
      Text("\(Text(weight).bold()) × \(reps)")
      if let rpe = row.rpe {
        Text("RPE " + selfNumber(rpe)).font(.caption2.bold())
          .foregroundStyle(Color.MeetPR.goldText)
      }
      if row.filmed {
        Image(systemName: "video.fill").font(.caption2).foregroundStyle(Color.MeetPR.success)
          .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
      }
    }
    .font(.footnote).monospacedDigit()
    .foregroundStyle(
      row.failed
        ? Color.MeetPR.dangerMuted
        : row.completed == nil ? Color.MeetPR.textMuted : Color.MeetPR.textPrimary
    )
    .padding(.horizontal, 9).padding(.vertical, 6)
    .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 8))
  }
}

private struct SelfSetFlow: Layout {
  private let spacing: CGFloat = 6

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    arrange(subviews, width: proposal.width ?? .infinity)
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    _ = arrange(subviews, width: bounds.width, origin: bounds.origin)
  }

  private func arrange(_ subviews: Subviews, width: CGFloat, origin: CGPoint? = nil) -> CGSize {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var height: CGFloat = 0
    var widest: CGFloat = 0
    for card in subviews {
      let ideal = card.sizeThatFits(.unspecified)
      let cardWidth = min(width, ceil(ideal.width))
      if x > 0, x + cardWidth > width {
        x = 0
        y += height + spacing
        height = 0
      }
      // Only a card wider than the entire row gets a constrained text proposal.
      let proposal = ProposedViewSize(width: cardWidth, height: nil)
      let size = ideal.width > width ? card.sizeThatFits(proposal) : ideal
      if let origin {
        card.place(
          at: CGPoint(x: origin.x + x, y: origin.y + y), anchor: .topLeading,
          proposal: proposal)
      }
      height = max(height, ceil(size.height))
      widest = max(widest, x + cardWidth)
      x += cardWidth + spacing
    }
    return CGSize(width: width.isFinite ? width : widest, height: y + height)
  }
}

extension SelfWorkout {
  var historySummary: String {
    var parts = coached ? [selfText("history.coachTag")] : []
    parts.append(selfText("workout.sets", ["n": String(doneCount)]))
    if let minutes { parts.append(selfText("review.minutes", ["n": String(minutes)])) }
    return parts.joined(separator: " · ")
  }
}

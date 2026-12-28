import DesignSystem
import SwiftUI

struct SelfHistory: View {
  let store: SelfTrainStore
  @State private var stats = false
  @State private var openedList = false
  @State private var month = SelfClock.day(.now)
  @State private var past: String?
  @State private var detail: SelfWorkout?
  @AppStorage private var mode: WorkoutCalendarMode
  private let key: String

  init(store: SelfTrainStore) {
    self.store = store
    key = "selfTrain.history." + store.student.uuidString
    _mode = AppStorage(wrappedValue: .names, key)
  }

  var body: some View {
    let data = store.ledger.calendar(today: SelfClock.day(.now))
    WorkoutCalendar(
      data: data, storageKey: key, onTap: tap,
      listContent: { date in
        SelfCalendarList(store: store, day: SelfClock.key(date.wrappedValue)) { detail = $0 }
          .onAppear {
            guard !openedList else { return }
            openedList = true
            if date.wrappedValue == data.today, let latest = data.workouts.max() {
              date.wrappedValue = latest
            }
          }
      },
      empty: { SelfStartEmpty(store: store) },
      trailing: { selected in
        Button {
          month = SelfClock.key(selected)
          stats = true
        } label: {
          Label(selfText("history.stats"), systemImage: "chart.bar.fill")
            .font(.subheadline.bold()).padding(.horizontal, 14).frame(minHeight: 44).selfAction()
        }
      }
    )
    // Empty cells still need tap targets, so the shared calendar's days map isn't empty.
    .onChange(of: mode) { if mode != .list { openedList = false } }
    .onChange(of: store.picker) { if store.picker != nil { stats = false } }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if data.workouts.isEmpty && mode != .list {
        SelfFlexibleRow {
          Image(systemName: "calendar").foregroundStyle(Color.MeetPR.goldText)
            .frame(width: 44, height: 44).background(Color.MeetPR.goldSoft, in: .circle)
          Text(selfText("history.empty")).font(.headline)
          Spacer(minLength: 0)
          Button {
            store.picker = .start
          } label: {
            Text(selfText("history.start")).font(.subheadline.bold())
              .padding(.horizontal, 14).frame(minHeight: 44).selfAction()
          }
        }.padding(14).selfPanel()
          .shadow(color: Color.MeetPR.cardShadow, radius: 12, y: 6).padding(16)
      }
    }
    .confirmationDialog(
      selfText("history.logDay"),
      isPresented: Binding(get: { past != nil }, set: { if !$0 { past = nil } }),
      presenting: past
    ) { day in
      Button(selfText("history.logDay")) { store.picker = .backfill(day) }
      Button(selfText("workout.cancel"), role: .cancel) {}
    }
    .selfDetail(store: store, workout: $detail)
    .selfPage(presented: $stats) { SelfStatistics(store: store, selected: month) }
    .refreshable { await store.refresh() }
  }

  private func tap(_ target: SelfCalendarAction) {
    switch target {
    case .start: store.picker = .start
    case .resume: store.enqueue { await store.returnToWorkout() }
    case .log(let day): past = day
    case .detail(let day): detail = store.ledger.history.first { $0.day == day }
    }
  }
}

struct SelfStartEmpty: View {
  let store: SelfTrainStore
  var body: some View {
    SelfEmpty(
      title: selfText("history.empty"),
      action: store.active == nil ? selfText("history.start") : nil,
      perform: { store.picker = .start })
  }
}

extension View {
  @ViewBuilder func selfDetail(store: SelfTrainStore, workout: Binding<SelfWorkout?>) -> some View {
    selfPage(item: workout) { item in SelfDayDetail(store: store, day: item.day) }
  }
}

struct SelfDayDetail: View {
  @Environment(\.dismiss) private var dismiss
  let store: SelfTrainStore
  let day: String
  @State private var watching: SelfVideoPlaylist?
  var body: some View {
    let list = store.ledger.history.filter { $0.day == day }
    let multiple = list.count > 1
    let name = list.first.map(store.ledger.title) ?? selfText("history.noneThatDay")
    VStack(spacing: 0) {
      SelfPageHeader(
        title: multiple ? selfText("history.multi", ["n": String(list.count)]) : name,
        subtitle: SelfClock.date(day).formatted(.dateTime.month().day().weekday()))
      ScrollView {
        VStack(alignment: .leading, spacing: 26) {
          ForEach(list.reversed()) { workout in
            VStack(alignment: .leading, spacing: 12) {
              if multiple { Text(store.ledger.title(workout)).font(.headline) }
              HStack(spacing: 12) {
                if workout.coached {
                  Text(selfText("history.coachTag")).font(.caption.bold()).padding(5)
                    .background(Color.MeetPR.coachNoteBase, in: .rect(cornerRadius: 6))
                }
                Text(summary(workout))
              }.font(.subheadline).foregroundStyle(Color.MeetPR.textSecondary)
              ForEach(workout.performed) { move in
                SelfHistoryMove(move: move, label: store.ledger.label(move.id)) { row in
                  watching = SelfVideoPlaylist(workout, selected: row.id)
                }
              }
              if workout.reflection != SelfReflection() {
                SelfReflectionCard(reflection: workout.reflection)
              }
            }
          }
        }.padding(.horizontal, 18).padding(.bottom, 20)
      }
      if store.canStart, let last = list.first {
        let resume = !last.coached && day == SelfClock.day(.now)
        let action =
          multiple ? selfText("history.resumeNamed", ["name": name]) : selfText("history.resume")
        Divider()
        Button {
          if resume {
            store.enqueue { await store.reopen(last) }
          } else {
            store.enqueue { await store.repeatLast(last) }
          }
          if store.showWorkout { dismiss() }
        } label: {
          Text(resume ? action : selfText("history.again")).bold()
            .frame(maxWidth: .infinity, minHeight: 56).selfAction()
        }.padding(.horizontal, 18).padding(.vertical, 12)
      }
    }.foregroundStyle(Color.MeetPR.textPrimary).background(Color.MeetPR.bgBase.ignoresSafeArea())
      .selfPage(item: $watching) { SelfVideoPage(store: store, playlist: $0) }
  }

  private func summary(_ workout: SelfWorkout) -> String {
    let sets = selfText("workout.sets", ["n": String(workout.doneCount)])
    return sets
      + (workout.minutes.map { " · " + selfText("review.minutes", ["n": String($0)]) } ?? "")
  }
}

private struct SelfReflectionCard: View {
  let reflection: SelfReflection
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if !reflection.goal.isEmpty { Text(selfText("review.goal") + " · " + reflection.goal) }
      if !reflection.achieved.isEmpty {
        Text(selfText("review.achieved") + " · " + reflection.achieved)
      }
      if !reflection.improve.isEmpty {
        Text(selfText("review.improve") + " · " + reflection.improve)
      }
    }.font(.body).padding(18).selfPanel()
  }
}

struct SelfHistoryMove: View {
  let move: SelfMove
  let label: String
  var watch: ((SelfSet) -> Void)?
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(label).font(.headline).padding(.bottom, 6)
      if !move.note.isEmpty { Text(move.note).font(.subheadline).padding(.bottom, 8) }
      ForEach(move.checked) { row in
        HStack(spacing: 6) {
          Group {
            if row.failed {
              Image(systemName: "xmark").accessibilityLabel(selfText("reward.failed", ["n": "1"]))
            } else {
              Text(move.number(row))
            }
          }.font(.footnote).frame(width: type.isAccessibilitySize ? 48 : 28, alignment: .leading)
          Text(
            (row.weight.map { selfNumber($0) + " kg" } ?? selfText("workout.bodyweight"))
              + " × " + String(row.reps ?? 0)
          ).font(.MeetPR.mono(size: 15, weight: .bold))
            .frame(maxWidth: .infinity, alignment: .leading)
          Text(row.rpe.map { "RPE " + selfNumber($0) } ?? "")
            .font(.MeetPR.mono(size: 14))
            .frame(width: type.isAccessibilitySize ? 90 : 68, alignment: .trailing)
          Group {
            if let watch, row.filmed {
              Button {
                watch(row)
              } label: {
                Image(systemName: "video.fill").foregroundStyle(Color.MeetPR.success)
                  .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                  .frame(width: 44, height: 38)
                  .background(Color.MeetPR.successTint, in: .rect(cornerRadius: 10))
                  .frame(height: 44).contentShape(.rect)
              }.accessibilityLabel(move.watchLabel(row))
            } else if watch != nil {
              Color.clear.frame(height: 44)
            }
          }.frame(width: 44)
        }.frame(minHeight: watch == nil ? 33 : 44)
          .foregroundStyle(row.failed ? Color.MeetPR.dangerMuted : Color.MeetPR.textPrimary)
      }
    }.padding(18).selfPanel()
  }
}

extension SelfMove {
  func number(_ row: SelfSet) -> String {
    if row.warmup { return selfText("workout.warmupMark") }
    return String(sets.prefix(while: { $0.id != row.id }).filter { !$0.warmup }.count + 1)
  }
}

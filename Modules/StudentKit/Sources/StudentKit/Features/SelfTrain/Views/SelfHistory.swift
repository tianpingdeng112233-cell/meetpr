import DesignSystem
import SwiftUI

struct SelfHistory: View {
  let store: SelfTrainStore
  @State private var date = SelfClock.date(SelfClock.offset(SelfClock.day(.now), by: -1))
  @State private var stats = false
  @State private var past = false
  @State private var detail: SelfWorkout?
  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 12) {
        HStack {
          Text(selfText("tab.history")).font(.MeetPR.display(size: 32))
          Spacer()
          Button(selfText("history.stats")) { stats = true }.padding(.horizontal, 16).frame(
            minHeight: 44
          ).selfAction()
        }
        if store.canStart {
          DatePicker(
            selfText("history.logDay"), selection: $date,
            in: ...SelfClock.date(SelfClock.offset(SelfClock.day(.now), by: -1)),
            displayedComponents: .date)
          Button(selfText("history.logDay")) {
            if let picker = store.picker {
              picker(.backfill(SelfClock.key(date)))
            } else {
              past = true
            }
          }.padding().selfAction()
        }
        if store.ledger.history.isEmpty { SelfStartEmpty(store: store) }
        ForEach(store.ledger.history) { workout in
          Button {
            detail = workout
          } label: {
            HStack {
              Text(workout.day)
              Text(store.ledger.title(workout)).bold()
              Spacer()
              if workout.coached { Text(selfText("history.coachTag")).font(.caption) }
              Image(systemName: "chevron.right")
            }.padding().background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 16))
          }
        }
      }.padding(18)
    }.sheet(isPresented: $past) { SelfStartList(store: store, past: SelfClock.key(date)) }
      .selfDetail(store: store, workout: $detail)
      .selfPage(presented: $stats) { SelfStatistics(store: store) }
      .refreshable { await store.refresh() }
  }
}

struct SelfStartEmpty: View {
  let store: SelfTrainStore
  var body: some View {
    SelfEmpty(
      title: selfText("history.empty"),
      action: store.active == nil ? selfText("history.start") : nil,
      perform: store.picker.map { picker in { picker(.start) } })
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
                SelfHistoryMove(move: move, label: store.ledger.label(move.id))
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
          if resume { store.reopen(last) } else { store.repeatLast(last) }
          if store.showWorkout { dismiss() }
        } label: {
          Text(resume ? action : selfText("history.again")).bold()
            .frame(maxWidth: .infinity, minHeight: 56).selfAction()
        }.padding(.horizontal, 18).padding(.vertical, 12)
      }
    }.foregroundStyle(Color.MeetPR.textPrimary).background(Color.MeetPR.bgBase.ignoresSafeArea())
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
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(label).font(.headline).padding(.bottom, 6)
      if !move.note.isEmpty { Text(move.note).font(.subheadline).padding(.bottom, 8) }
      ForEach(move.checked) { row in
        SelfFlexibleRow(spacing: 10) {
          Group {
            if row.failed {
              Image(systemName: "xmark").accessibilityLabel(selfText("reward.failed", ["n": "1"]))
            } else {
              Text(move.number(row))
            }
          }.font(.footnote).frame(minWidth: 24, alignment: .leading)
          Text(
            (row.weight.map { selfNumber($0) + " kg" } ?? selfText("workout.bodyweight"))
              + " × " + String(row.reps ?? 0)
          ).font(.MeetPR.mono(size: 15, weight: .bold))
          Spacer(minLength: 0)
          if let rpe = row.rpe { Text("RPE " + selfNumber(rpe)).font(.MeetPR.mono(size: 14)) }
        }.frame(minHeight: 33)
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

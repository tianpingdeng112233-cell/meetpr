import DesignSystem
import SwiftUI

struct SelfHistory: View {
  let store: SelfTrainStore
  @State private var date = SelfClock.date(SelfClock.offset(SelfClock.day(.now), by: -1))
  @State private var past = false
  @State private var detail: SelfWorkout?
  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 12) {
        Text(selfText("tab.history")).font(.MeetPR.display(size: 32))
        if store.canStart {
          DatePicker(
            selfText("history.logDay"), selection: $date,
            in: ...SelfClock.date(SelfClock.offset(SelfClock.day(.now), by: -1)),
            displayedComponents: .date)
          Button(selfText("history.logDay")) { past = true }.padding().selfAction()
        }
        if store.ledger.history.isEmpty { Text(selfText("history.empty")) }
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
      .sheet(item: $detail) { item in SelfDayDetail(store: store, day: item.day) }
      .refreshable { await store.refresh() }
  }
}

struct SelfDayDetail: View {
  @Environment(\.dismiss) private var dismiss
  let store: SelfTrainStore
  let day: String
  var body: some View {
    let list = store.ledger.history.filter { $0.day == day }
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          ForEach(list.reversed()) { workout in
            Text(store.ledger.title(workout)).font(.title3.bold())
            HStack {
              if workout.coached { Text(selfText("history.coachTag")) }
              Text(selfText("workout.sets", ["n": String(workout.doneCount)]))
              if let minutes = workout.minutes {
                Text(selfText("review.minutes", ["n": String(minutes)]))
              }
            }.font(.subheadline)
            ForEach(workout.exercises.filter { !$0.checked.isEmpty }) { move in
              SelfHistoryMove(move: move, label: store.ledger.label(move.id))
            }
            let reflection = workout.reflection
            if !reflection.goal.isEmpty { Text(selfText("review.goal") + " · " + reflection.goal) }
            if !reflection.achieved.isEmpty {
              Text(selfText("review.achieved") + " · " + reflection.achieved)
            }
            if !reflection.improve.isEmpty {
              Text(selfText("review.improve") + " · " + reflection.improve)
            }
          }
        }.padding(18)
      }.background(Color.MeetPR.bgBase).navigationTitle(day)
        .toolbar { Button(selfText("history.close")) { dismiss() } }
        .safeAreaInset(edge: .bottom) {
          if store.canStart, let last = list.first {
            let resume = !last.coached && day == SelfClock.day(.now)
            Button {
              dismiss()
              if resume { store.reopen(last) } else { store.repeatLast(last) }
            } label: {
              Text(selfText(resume ? "history.resume" : "history.again")).bold()
                .frame(maxWidth: .infinity, minHeight: 52).selfAction()
            }.padding()
          }
        }
    }
  }
}

struct SelfHistoryMove: View {
  let move: SelfMove
  let label: String
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(label).font(.headline)
      if !move.note.isEmpty { Text(move.note) }
      ForEach(move.checked) { row in
        HStack {
          if row.failed { Image(systemName: "xmark") } else { Text(move.number(row)) }
          Text(
            (row.weight.map { selfNumber($0) + " kg" } ?? selfText("workout.bodyweight"))
              + " × " + String(row.reps ?? 0)
          ).bold()
          Spacer()
          if let rpe = row.rpe { Text("RPE " + selfNumber(rpe)) }
        }.font(.MeetPR.mono(size: 14)).foregroundStyle(
          row.failed ? Color.MeetPR.dangerMuted : Color.MeetPR.textPrimary)
      }
    }.padding(18).background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 16))
  }
}

extension SelfMove {
  func number(_ row: SelfSet) -> String {
    if row.warmup { return selfText("workout.warmupMark") }
    return String(sets.prefix(while: { $0.id != row.id }).filter { !$0.warmup }.count + 1)
  }
}

import CoreModels
import DesignSystem
import Networking
import SwiftUI

extension SelfLedger {
  var playDays: [SelfDayDTO] {
    var seen = Set(days.map(\.name))
    var result = days
    for workout in history {
      let name = title(workout)
      let family = workout.exercises.first.flatMap { catalog[$0.id]?.mainLiftFamily }
      guard !workout.name.isEmpty || family != nil, seen.insert(name).inserted else { continue }
      result.append(
        SelfDayDTO(
          id: workout.id, name: name, position: result.count,
          exerciseIds: workout.exercises.map(\.id)))
    }
    return result
  }
}

struct SelfHome: View {
  let store: SelfTrainStore
  @State private var detail: SelfWorkout?
  var body: some View {
    let today = SelfClock.day(.now)
    let ledger = store.ledger
    let history = ledger.history
    let days = ledger.playDays
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        MeetPRMark.header
        HStack(alignment: .lastTextBaseline) {
          Text(selfText("home.today")).font(.MeetPR.display(size: 32))
          Spacer()
          Group {
            if history.isEmpty {
              Text(SelfClock.date(today), format: .dateTime.month().day())
            } else {
              Text(selfText("home.weekCount", ["n": String(ledger.weekCount(through: today))]))
            }
          }.font(.subheadline).foregroundStyle(Color.MeetPR.textSecondary)
        }
        SelfWeek(store: store, today: today, detail: $detail)
        Text(selfText("home.days")).font(.headline)
        VStack(spacing: 0) {
          ForEach(days) { day in
            SelfDayRow(store: store, day: day, detail: $detail)
            if day.id != days.last?.id { Divider() }
          }
          if days.isEmpty { Text(selfText("home.noDays")).padding() }
        }.background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 16))
        if store.active == nil, let picker = store.picker {
          Button(selfText("home.newDay"), systemImage: "plus") { picker(.createDay) }
        }
      }.padding(.horizontal, 18).padding(.vertical, 8)
    }.refreshable { await store.refresh() }
      .sheet(item: $detail) { item in SelfDayDetail(store: store, day: item.day) }
  }
}

private struct SelfWeek: View {
  let store: SelfTrainStore
  let today: String
  @Binding var detail: SelfWorkout?
  @State private var selected: String?
  var body: some View {
    let monday = SelfClock.monday(today)
    let history = store.ledger.history
    HStack(alignment: .top, spacing: 0) {
      ForEach(0..<7, id: \.self) { index in
        let key = SelfClock.offset(monday, by: index)
        let date = SelfClock.date(key)
        let last = history.first { $0.day == key }
        Button {
          if let last {
            detail = last
          } else if key == today && store.active != nil {
            store.returnToWorkout()
          } else {
            selected = key
          }
        } label: {
          VStack(spacing: 6) {
            Text(date, format: .dateTime.weekday(.abbreviated)).font(.caption).minimumScaleFactor(
              0.6)
            Text(date, format: .dateTime.day()).font(.MeetPR.mono(size: 16, weight: .semibold))
              .frame(width: 36, height: 36)
              .background(last == nil ? Color.clear : Color.MeetPR.selfAction, in: .circle)
              .overlay { if key == today { Circle().stroke(Color.MeetPR.gold500, lineWidth: 2) } }
              .overlay(alignment: .bottomTrailing) {
                if last != nil {
                  Image(systemName: "checkmark.circle.fill").font(.caption)
                    .foregroundStyle(Color.MeetPR.success)
                }
              }
            if let last {
              Text(String(store.ledger.title(last).prefix(4))).font(.caption2)
                .foregroundStyle(Color.MeetPR.goldText)
            }
          }.frame(maxWidth: .infinity, minHeight: 82, alignment: .top)
        }.disabled(key > today || (last == nil && key < today && !store.canStart))
      }
    }
    .sheet(isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } })) {
      SelfStartList(store: store, past: selected == today ? nil : selected)
    }
  }
}

private struct SelfDayRow: View {
  let store: SelfTrainStore
  let day: SelfDayDTO
  @Binding var detail: SelfWorkout?
  var body: some View {
    let ledger = store.ledger
    let last = ledger.history.first { ledger.title($0) == day.name }
    let playing = store.active.map { ledger.title($0) == day.name } == true
    let paused = store.active?.pausedAt != nil
    HStack {
      Button {
        if playing {
          store.returnToWorkout()
        } else if let last {
          detail = last
        } else {
          store.play(day)
        }
      } label: {
        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Text(day.name).font(.headline)
            if playing {
              Text(selfText(paused ? "home.paused" : "home.active")).font(.caption)
                .foregroundStyle(Color.MeetPR.success)
            } else if let last {
              Text(SelfClock.date(last.day), format: .dateTime.month().day()).font(.caption)
            }
          }
          Text(day.exerciseIds.map(ledger.label).joined(separator: " · "))
            .lineLimit(1).font(.subheadline).foregroundStyle(Color.MeetPR.textSecondary)
        }.frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
      }.disabled(!playing && last == nil && !store.canStart)
      if let top = last?.exercises.first?.top, let value = top.weight {
        Text(selfNumber(value) + " kg × " + String(top.reps ?? 0)).font(.caption.bold())
      }
      if store.canStart || playing {
        Button {
          if playing { store.togglePause() } else { store.play(day) }
        } label: {
          Image(systemName: playing && !paused ? "pause.fill" : "play.fill")
            .font(.caption).frame(width: 38, height: 38).selfAction().frame(width: 44, height: 44)
        }.accessibilityLabel(
          selfText(playing ? (paused ? "tab.resume" : "tab.pause") : "tab.start"))
      }
    }.padding(.horizontal, 14)
  }
}

struct SelfStartList: View {
  @Environment(\.dismiss) private var dismiss
  let store: SelfTrainStore
  let past: String?
  var body: some View {
    NavigationStack {
      List {
        Section(selfText("home.days")) {
          ForEach(store.ledger.playDays) { day in
            Button(day.name) {
              dismiss()
              store.play(day, past: past)
            }
          }
        }
        Section(selfText("history.again")) {
          ForEach(store.ledger.history) { workout in
            Button(store.ledger.title(workout) + " · " + workout.day) {
              dismiss()
              store.repeatLast(workout, past: past)
            }
          }
        }
      }.disabled(!store.canStart)
        .navigationTitle(selfText(past == nil ? "tab.start" : "history.logDay"))
    }
  }
}

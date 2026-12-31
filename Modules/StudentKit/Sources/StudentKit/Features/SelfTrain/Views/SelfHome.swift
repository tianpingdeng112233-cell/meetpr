import CoreModels
import DesignSystem
import Networking
import SwiftUI

struct SelfHome: View {
  let store: SelfTrainStore
  @Environment(UpdateNotesSession.self) private var updates: UpdateNotesSession?
  @Environment(\.isStudentPresentationBlocked) private var blocked
  @Environment(\.scenePhase) private var scenePhase
  private var mayLinkPhone: Bool {
    updates?.phoneReady == true && scenePhase == .active && !blocked && !trend
      && detail == nil && store.picker == nil && store.ring.model.phase == .idle
      && store.exitWarning == nil && store.active == nil && !store.choice
  }

  @State private var detail: SelfWorkout?
  @State private var trend = false

  var body: some View {
    let today = SelfClock.day(.now)
    let home = store.home(on: today)
    let days = home.days
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        MeetPRMark(height: 20).padding(.bottom, 9)
        SelfFlexibleRow {
          Text(selfText("home.today")).font(.MeetPR.display(size: 32))
          Spacer(minLength: 0)
          Group {
            if home.latestByDay.isEmpty {
              Text(SelfClock.date(today), format: .dateTime.month().day())
            } else {
              Text(selfText("home.weekCount", ["n": String(home.weekCount)]))
            }
          }.font(.MeetPR.body(size: 14)).foregroundStyle(Color.MeetPR.textMuted)
        }
        SelfWeek(store: store, today: today, detail: $detail)
          .padding(.horizontal, -6).padding(.top, 14).padding(.bottom, 18)
        Text(selfText("home.days")).font(.MeetPR.body(size: 18, weight: .bold)).padding(.bottom, 10)
        if days.isEmpty {
          SelfEmpty(
            title: selfText("home.noDays"), symbol: "dumbbell",
            action: store.active == nil ? selfText("home.newDay") : nil,
            perform: { store.picker = .createDay })
        } else {
          VStack(spacing: 0) {
            ForEach(days) { day in
              SelfDayRow(
                store: store, day: day, last: home.latest[day.name], today: today, detail: $detail)
              if day.id != days.last?.id { Divider().padding(.horizontal, 16) }
            }
          }.padding(.vertical, 2).selfPanel().clipShape(.rect(cornerRadius: 16))
          if store.active == nil {
            Button {
              store.picker = .createDay
            } label: {
              Label(selfText("home.newDay"), systemImage: "plus").font(.body.bold())
                .frame(maxWidth: .infinity, minHeight: 50).foregroundStyle(Color.MeetPR.goldText)
                .background(Color.MeetPR.surfaceCard, in: .capsule)
                .overlay { Capsule().stroke(Color.MeetPR.gold500) }
            }.disabled(!store.canCreateDay).opacity(store.canCreateDay ? 1 : 0.45).padding(.top, 12)
          }
        }
        SelfTotalCard(data: home.trend, plot: home.totalPlot) {
          trend = true
        }
        .padding(.top, 16)
      }.padding(.horizontal, 18).padding(.top, 4).padding(.bottom, 20)
    }.refreshable { await store.refresh() }
      .onChange(of: mayLinkPhone, initial: true) { _, eligible in
        updates?.considerPhone(eligible: eligible, account: updates?.phone)
      }
      .selfPage(presented: $trend) { SelfTrendPage(store: store, kind: .e1rm) }
      .selfDetail(store: store, workout: $detail)
  }
}

private struct SelfWeek: View {
  let store: SelfTrainStore
  let today: String
  @Binding var detail: SelfWorkout?
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    let monday = SelfClock.monday(today)
    let latest = store.home(on: today).latestByDay
    let columns = size.isAccessibilitySize ? 3 : 7
    LazyVGrid(
      columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: columns),
      alignment: .leading
    ) {
      ForEach(0..<7, id: \.self) { index in
        let key = SelfClock.offset(monday, by: index)
        let last = latest[key]
        Button {
          if key == today && store.active != nil {
            store.enqueue { await store.returnToWorkout() }
          } else if let last {
            detail = last
          } else {
            store.picker = key == today ? .start : .backfill(key)
          }
        } label: {
          SelfWeekCell(day: key, today: key == today, name: last.map(store.ledger.title))
        }.disabled(key > today || (last == nil && key < today && !store.canStart))
      }
    }
  }
}

struct SelfWeekCell: View {
  let day: String
  let today: Bool
  let name: String?
  var language: InterfaceLanguage = .current

  private var shortName: String {
    guard let name else { return "" }
    if language == .english {
      return name.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
    }
    return String(name.prefix(4))
  }

  @Environment(\.dynamicTypeSize) private var size
  var body: some View {
    let date = SelfClock.date(day)
    let diameter: CGFloat = size.isAccessibilitySize ? 60 : 40
    VStack(spacing: 7) {
      Text(date, format: .dateTime.weekday(.abbreviated)).font(.MeetPR.body(size: 12.5))
        .foregroundStyle(today ? Color.MeetPR.goldText : Color.MeetPR.textMuted)
      Text(String(Calendar.current.component(.day, from: date))).font(
        .MeetPR.mono(size: 17, weight: today || name != nil ? .bold : .medium)
      )
      .lineLimit(1).minimumScaleFactor(0.4).frame(width: diameter, height: diameter)
      .foregroundStyle(
        today
          ? Color.MeetPR.textPrimary : name == nil ? Color.MeetPR.textMuted : Color.MeetPR.goldText
      )
      .background(name == nil ? Color.clear : Color.MeetPR.selfAction, in: .circle)
      .overlay { if today { Circle().stroke(Color.MeetPR.gold500, lineWidth: 2) } }
      .overlay(alignment: .bottomTrailing) {
        if name != nil {
          Image(systemName: "checkmark.circle.fill").font(.system(size: 15))
            .foregroundStyle(Color.MeetPR.success).background(Color.MeetPR.surfaceCard, in: .circle)
            .offset(x: 3, y: 3)
        }
      }
      Text(shortName).font(.MeetPR.body(size: 11.5, weight: .semibold))
        .lineLimit(1).truncationMode(.tail)
        .foregroundStyle(Color.MeetPR.goldText).frame(minHeight: 15)
    }.frame(maxWidth: .infinity, alignment: .top).accessibilityElement(children: .combine)
  }
}

private struct SelfDayRow: View {
  let store: SelfTrainStore
  let day: SelfDayDTO
  let last: SelfWorkout?
  let today: String
  @Binding var detail: SelfWorkout?
  @State private var swipe = AllDaySwipeDelete.TapState.idle
  @State private var close = 0
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    let ledger = store.ledger
    let playing = store.active.map { ledger.title($0) == day.name } == true
    let paused = store.active?.pausedAt != nil
    HStack(spacing: 10) {
      Button {
        guard swipe == .idle else {
          close += 1
          return
        }
        if playing {
          store.enqueue { await store.returnToWorkout() }
        } else if let last {
          detail = last
        } else {
          store.enqueue { await store.play(day) }
        }
      } label: {
        SelfFlexibleRow {
          VStack(alignment: .leading, spacing: 5) {
            SelfFlexibleRow {
              Text(day.name).font(.MeetPR.body(size: 17, weight: .semibold))
              if playing {
                Text(selfText(paused ? "home.paused" : "home.active")).font(.footnote.bold())
                  .foregroundStyle(Color.MeetPR.success)
              } else if let last {
                let gap = SelfClock.distance(SelfClock.date(last.day), SelfClock.date(today))
                Text(
                  gap == 0 ? selfText("home.today") : selfText("home.daysAgo", ["n": String(gap)])
                )
                .font(.footnote).foregroundStyle(Color.MeetPR.textSecondary)
              }
            }
            Text(day.exerciseIds.map(ledger.label).joined(separator: " · "))
              .lineLimit(size.isAccessibilitySize ? nil : 1)
              .font(.MeetPR.body(size: 13.5)).foregroundStyle(Color.MeetPR.textSecondary)
          }.frame(maxWidth: .infinity, alignment: .leading)
          if let top = last?.exercises.first?.top, let weight = top.weight {
            HStack(spacing: 3) {
              Text(selfNumber(weight)).font(.MeetPR.mono(size: 15, weight: .bold))
              Text("kg × " + String(top.reps ?? 0)).font(.MeetPR.mono(size: 12.5))
            }.layoutPriority(1)
          }
        }.padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
          .contentShape(.rect)
      }.disabled(!playing && last == nil && !store.canStart)
        .opacity(!playing && !store.canStart ? 0.5 : 1)
      if store.canStart || playing {
        Button {
          guard swipe == .idle else {
            close += 1
            return
          }
          if playing {
            store.enqueue { await store.togglePause() }
          } else {
            store.enqueue { await store.play(day) }
          }
        } label: {
          Image(systemName: playing && !paused ? "pause.fill" : "play.fill").font(.footnote)
            .foregroundStyle(playing ? Color.MeetPR.surfaceCard : Color.MeetPR.goldCTA)
            .frame(width: 40, height: 40)
            .background(playing ? Color.MeetPR.goldCTA : Color.MeetPR.finishBase, in: .circle)
            .overlay { Circle().stroke(Color.MeetPR.gold500.opacity(0.55), lineWidth: 1.5) }
            .frame(width: 44, height: 44)
        }.accessibilityLabel(
          selfText(playing ? (paused ? "tab.resume" : "tab.pause") : "tab.start"))
      }
    }.padding(.horizontal, 16)
      .background(playing ? Color.MeetPR.finishBase : Color.MeetPR.surfaceCard)
      .modifier(
        AllDaySwipeDeleteModifier(
          enabled: !playing && ledger.days.contains(day), rowID: day.id, tapState: $swipe,
          closeRequest: close, hint: nil,
          onDelete: { store.enqueue { await store.deleteDay(day) } },
          actionTitle: selfText("home.delete")))
  }
}

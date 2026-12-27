import CoreModels
import DesignSystem
import SwiftUI

struct SelfStatistics: View {
  let store: SelfTrainStore
  @State private var selected: String
  @State private var yearly = false
  @State private var trend = false
  @State private var picking = false

  init(store: SelfTrainStore, selected: String = SelfClock.day(.now)) {
    self.store = store
    _selected = State(initialValue: selected)
  }

  var body: some View {
    let today = SelfClock.day(.now)
    let history = store.ledger.history
    let period = SelfPeriod(ledger: store.ledger, selected: selected, yearly: yearly, today: today)
    VStack(spacing: 0) {
      SelfPageHeader(title: selfText("stats.title"))
      ScrollView {
        VStack(spacing: 14) {
          SelfFlexibleRow {
            Button {
              picking = true
            } label: {
              HStack {
                Text(
                  yearly
                    ? SelfClock.date(selected).formatted(.dateTime.year())
                    : SelfClock.date(selected).formatted(.dateTime.year().month())
                )
                .font(.MeetPR.body(size: 22, weight: .bold))
                Image(systemName: "chevron.down").font(.footnote)
              }.frame(minHeight: 44)
            }
            Spacer(minLength: 0)
            Picker(selfText("history.stats"), selection: $yearly) {
              Text(selfText("stats.month")).tag(false)
              Text(selfText("stats.year")).tag(true)
            }.pickerStyle(.segmented).frame(maxWidth: 148)
          }
          if history.isEmpty {
            SelfStartEmpty(store: store)
          } else if period.summary.count < 1 {
            SelfEmpty(title: selfText(yearly ? "stats.emptyYear" : "stats.emptyMonth"))
          } else {
            SelfStatsSummary(row: period.summary)
            VStack(alignment: .leading, spacing: 8) {
              SelfFlexibleRow(spacing: 0) {
                HStack(spacing: 0) {
                  Text(selfText("stats.e1rmChange")).font(.headline)
                  SelfHelpButton(topic: .e1rm)
                }
                Spacer(minLength: 0)
                Button {
                  trend = true
                } label: {
                  HStack(spacing: 4) {
                    Text(selfText("stats.curve"))
                    Image(systemName: "chevron.right").font(.caption)
                  }.font(.subheadline.bold()).foregroundStyle(Color.MeetPR.goldText)
                    .frame(minHeight: 44)
                }
              }
              SelfStatsTable(period: period, changes: true)
            }.padding(18).selfPanel()
            VStack(alignment: .leading, spacing: 8) {
              Text(selfText(yearly ? "stats.monthly" : "stats.weekly")).font(.headline)
              SelfStatsTable(period: period, changes: false)
            }.padding(18).selfPanel()
          }
        }.padding(.horizontal, 18).padding(.bottom, 20)
      }
    }.foregroundStyle(Color.MeetPR.textPrimary).background(Color.MeetPR.bgBase.ignoresSafeArea())
      .buttonStyle(.plain)
      .selfPage(presented: $trend) { SelfTrendPage(store: store, kind: .e1rm) }
      .sheet(isPresented: $picking) {
        SelfPeriodPicker(
          selected: $selected, yearly: yearly, earliest: history.last?.day ?? today, today: today
        )
        .presentationDetents([.medium, .large])
      }
  }
}

private struct SelfPeriodPicker: View {
  @Binding var selected: String
  let yearly: Bool
  let earliest: String
  let today: String
  @Environment(\.dismiss) private var dismiss
  @State private var year = 0
  var body: some View {
    let first = Int(earliest.prefix(4)) ?? 1
    let last = Int(today.prefix(4)) ?? first
    ScrollView {
      if yearly {
        ForEach((min(first, last)...last).reversed(), id: \.self) { value in
          Button(String(value)) {
            selected = String(value) + "-01-01"
            dismiss()
          }
          .frame(maxWidth: .infinity, minHeight: 52)
        }
      } else {
        HStack {
          Button {
            year -= 1
          } label: {
            Image(systemName: "chevron.left").frame(width: 44, height: 44)
          }
          .disabled(year <= first)
          Spacer()
          Text(String(year)).font(.headline)
          Spacer()
          Button {
            year += 1
          } label: {
            Image(systemName: "chevron.right").frame(width: 44, height: 44)
          }
          .disabled(year >= last)
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88))]) {
          ForEach(1...12, id: \.self) { month in
            let day = String(year) + (month < 10 ? "-0" : "-") + String(month) + "-01"
            Button {
              selected = day
              dismiss()
            } label: {
              Text(SelfClock.date(day), format: .dateTime.month(.abbreviated))
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(
                  day.prefix(7) == selected.prefix(7)
                    ? Color.MeetPR.selfAction : Color.MeetPR.surfaceCard,
                  in: .rect(cornerRadius: 12))
            }.disabled(day > today || day.prefix(7) < earliest.prefix(7))
          }
        }
      }
    }.padding(18).background(Color.MeetPR.bgBase)
      .onAppear { year = Int(selected.prefix(4)) ?? last }
  }
}

private struct SelfStatsSummary: View {
  let row: SelfPeriodRow
  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 8) {
        metrics()
      }.fixedSize(horizontal: false, vertical: true)
      VStack(alignment: .leading, spacing: 8) { metrics() }
    }.padding(.horizontal, 14).padding(.vertical, 15).selfPanel()
  }

  @ViewBuilder private func metrics() -> some View {
    metric("volume", selfNumber(row.volume), "kg")
    Spacer(minLength: 0)
    Divider()
    metric("count", String(row.count), selfText("stats.times"))
    Spacer(minLength: 0)
    Divider()
    metric(
      "avgTime", row.minutes.map(String.init) ?? "—",
      row.minutes == nil ? "" : selfText("stats.min"))
  }

  private func metric(_ key: String, _ value: String, _ unit: String) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 0) {
        Text(selfText("stats." + key)).font(.MeetPR.body(size: 12.5)).foregroundStyle(
          Color.MeetPR.textSecondary)
        if key == "volume" { SelfHelpButton(topic: .volume).padding(.horizontal, -4) }
      }.lineLimit(1).fixedSize(horizontal: true, vertical: false)
        .frame(minHeight: 28).padding(.vertical, key == "volume" ? -8 : 0)
      HStack(alignment: .firstTextBaseline, spacing: 3) {
        Text(value).font(.MeetPR.body(size: 21, weight: .bold))
        Text(unit).font(.caption)
      }.lineLimit(1).fixedSize(horizontal: true, vertical: false)
    }
  }
}

private struct SelfStatsTable: View {
  let period: SelfPeriod
  let changes: Bool
  @Environment(\.dynamicTypeSize) private var size
  var body: some View {
    let labels =
      changes ? ["lift", "first", "lastV", "change"] : ["date", "volumeKg", "sessions", "avgTime"]
    VStack(spacing: 0) {
      if !size.isAccessibilitySize {
        SelfStatsLine(cells: labels.map { selfText("stats." + $0) }, labels: labels, heading: true)
      }
      if changes {
        ForEach(period.changes.indices, id: \.self) { index in
          let item = period.changes[index]
          let delta = item.first.flatMap { first in item.last.map { $0 - first } }
          Divider()
          SelfStatsLine(
            cells: [
              item.lift?.selfLabel ?? selfText("stats.total"),
              item.first.map(SelfTrendKind.e1rm.number) ?? "—",
              item.last.map(SelfTrendKind.e1rm.number) ?? "—",
              delta.map { ($0 > 0 ? "+" : "") + SelfTrendKind.e1rm.number($0) } ?? "—",
            ], labels: labels, total: item.lift == nil, positive: (delta ?? 0) > 0)
        }
      } else {
        ForEach(period.rows.indices, id: \.self) { index in
          let row = period.rows[index]
          Divider()
          SelfStatsLine(
            cells: [
              row.title, selfNumber(row.volume), String(row.count),
              row.minutes.map { selfText("review.minutes", ["n": String($0)]) } ?? "—",
            ],
            labels: labels)
        }
      }
    }
  }
}

private struct SelfStatsLine: View {
  let cells: [String]
  let labels: [String]
  var heading = false
  var total = false
  var positive = false
  @Environment(\.dynamicTypeSize) private var size
  var body: some View {
    SelfFlexibleRow(spacing: 4) {
      ForEach(cells.indices, id: \.self) { index in
        HStack {
          if size.isAccessibilitySize && index > 0 {
            Text(selfText("stats." + labels[index])).foregroundStyle(Color.MeetPR.textMuted)
            Spacer()
          }
          Text(cells[index]).bold(total || (positive && index == 3))
            .foregroundStyle(
              positive && index == 3
                ? Color.MeetPR.success
                : heading ? Color.MeetPR.textSecondary : Color.MeetPR.textPrimary)
        }.frame(maxWidth: .infinity, alignment: index == 0 ? .leading : .trailing)
      }
    }.font(.MeetPR.body(size: heading ? 12.5 : 15)).monospacedDigit()
      .padding(.vertical, heading ? 8 : 11)
  }
}

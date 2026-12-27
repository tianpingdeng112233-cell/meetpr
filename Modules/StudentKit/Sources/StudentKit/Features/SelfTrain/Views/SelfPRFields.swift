import CoreModels
import DesignSystem
import SwiftUI

struct SelfPRFields: View {
  let store: SelfTrainStore
  let data: SelfTrendData
  let initialFocus: LiftFamily?
  @FocusState private var focused: LiftFamily?
  @State private var drafts: [LiftFamily: String] = [:]
  var body: some View {
    VStack(spacing: 0) {
      ForEach(LiftFamily.allCases, id: \.self) { lift in
        if lift != .squat { Divider() }
        SelfFlexibleRow(spacing: 8) {
          Text(lift.selfLabel).font(.headline).frame(minWidth: 44, alignment: .leading)
          HStack(spacing: 8) {
            step(lift, -2.5)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
              TextField(
                selfText("trend.fill"),
                text: Binding(
                  get: { drafts[lift] ?? saved(lift) }, set: { drafts[lift] = $0 })
              )
              .focused($focused, equals: lift).textFieldStyle(.plain)
              .font(.MeetPR.body(size: 22, weight: .bold))
              .multilineTextAlignment(.center).accessibilityLabel(lift.selfLabel + " PR")
              #if os(iOS)
                .keyboardType(.decimalPad)
              #endif
              if !(drafts[lift] ?? saved(lift)).isEmpty {
                Text("kg").font(.footnote).foregroundStyle(Color.MeetPR.textSecondary)
              }
            }.padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 48)
              .overlay {
                RoundedRectangle(cornerRadius: 14).stroke(
                  focused == lift ? Color.MeetPR.gold500 : Color.MeetPR.borderDefault)
              }
            step(lift, 2.5)
          }
        }.padding(.vertical, 8)
      }
    }.padding(.horizontal, 16).padding(.vertical, 4).selfPanel()
      .onChange(of: focused) { old, _ in if let old { save(old) } }
      .onDisappear { for lift in LiftFamily.allCases { save(lift) } }
      .task { focused = initialFocus }
      #if os(iOS)
        .toolbar {
          ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button(selfText("workout.complete")) { focused = nil }
          }
        }
      #endif
  }

  private func saved(_ lift: LiftFamily) -> String {
    data.current(lift).map(selfNumber) ?? ""
  }

  private func save(_ lift: LiftFamily) {
    guard let draft = drafts.removeValue(forKey: lift) else { return }
    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines).replacing(",", with: ".")
    if text.isEmpty {
      store.enqueue { await store.record(lift, weight: nil) }
    } else if let value = Double(text), value.isFinite, value >= 0, selfNumber(value) != saved(lift)
    {
      store.enqueue { await store.record(lift, weight: value) }
    }
  }

  private func step(_ lift: LiftFamily, _ amount: Double) -> some View {
    Button {
      if let focused { save(focused) }
      focused = nil
      store.enqueue { await store.stepRecord(lift, by: amount) }
    } label: {
      Image(systemName: amount > 0 ? "plus" : "minus").font(.title3)
        .frame(width: 48, height: 48).background(
          Color.MeetPR.surfaceKey, in: .rect(cornerRadius: 14))
    }.accessibilityLabel(lift.selfLabel + (amount > 0 ? " +2.5 kg" : " −2.5 kg"))
      .disabled(amount < 0 && (drafts[lift] ?? saved(lift)).isEmpty)
  }
}

import DesignSystem
import SwiftUI

struct SelfPad: View {
  let store: SelfTrainStore
  let move: SelfMove
  let row: SelfSet
  let cell: SelfCell
  @Binding var selection: SelfCell?
  @Binding var input: String?
  @Environment(\.dynamicTypeSize) private var type
  var body: some View {
    VStack(spacing: 0) {
      MeetPRNumberPadDismissButton { selection = nil }
        .frame(maxWidth: .infinity, alignment: .trailing)
      VStack(spacing: 10) {
        SelfPadHeader(store: store, move: move, row: row)
        MeetPRNumberPadQuickPicks(field: .rpe, selected: row.rpe.map(selfNumber) ?? "") { value in
          store.update {
            $0.edit(row.id) { $0.rpe = $0.rpe == Double(value) ? nil : Double(value) }
          }
        }
        HStack(spacing: 8) {
          MeetPRDigitGrid(
            field: cell.weight ? .weight : .reps, onDigit: enter, onDelete: { enter("") })
          VStack(spacing: 8) {
            Button(selfText("workout.addSet")) { selection = store.addSet(move) }
              .disabled(move.sets.count >= 50).selfPadKey()
            ForEach([true, false], id: \.self) { upward in
              Button(selfText(upward ? "workout.fillUp" : "workout.fillDown")) {
                store.update { $0.fill(from: row.id, up: upward, weight: cell.weight) }
              }.selfPadKey()
            }
            Button {
              if !cell.weight && input == "" { return }
              selection = store.tick(row, move: move, keepChecked: true)
            } label: {
              Label(selfText("workout.complete"), systemImage: "checkmark")
                .font(.subheadline.bold()).foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Color.MeetPR.success, in: .rect(cornerRadius: 11))
            }
          }.frame(width: type.isAccessibilitySize ? 104 : 82)
        }
      }.padding(.horizontal, 16).padding(.bottom, 10)
        .background(
          Color.MeetPR.surfaceCard, in: .rect(topLeadingRadius: 20, topTrailingRadius: 20))
    }
  }

  private func enter(_ key: String) {
    var text = input ?? ""
    if key.isEmpty {
      if input == nil {
        text = (cell.weight ? row.weight.map(selfNumber) : row.reps.map(String.init)) ?? ""
      }
      if !text.isEmpty { text.removeLast() }
    } else {
      if key == "." && text.isEmpty { text = "0" }
      text += key
      let parts = text.split(separator: ".", omittingEmptySubsequences: false)
      guard !text.hasPrefix("."), parts.count <= (cell.weight ? 2 : 1),
        (parts.first?.count ?? 0) <= 3, parts.count < 2 || parts[1].count <= 2
      else { return }
    }
    input = text
    store.update { $0.input(text, cell: cell) }
  }
}

extension View {
  fileprivate func selfPadKey() -> some View {
    font(.footnote.bold()).multilineTextAlignment(.center)
      .frame(maxWidth: .infinity, minHeight: 52)
      .background(Color.MeetPR.surfaceKey, in: .rect(cornerRadius: 11))
  }
}

private struct SelfPadHeader: View {
  let store: SelfTrainStore
  let move: SelfMove
  let row: SelfSet

  var body: some View {
    let effort = row.rpe.map(selfNumber)
    let detail = EffortExplainer.content(for: .rpe).rows.first { $0.value == effort }?.description
    let number =
      row.warmup ? selfText("workout.warmupSet") : selfText("workout.setN", ["n": move.number(row)])
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 3) {
        Text("RPE").bold()
        EffortExplainerButton(kind: .rpe)
        Text(detail ?? selfText("workout.optional"))
        Text(store.ledger.label(move.id) + " · " + number)
        Spacer(minLength: 2)
        SelfWarmupToggle(store: store, row: row)
      }.fixedSize(horizontal: true, vertical: false)
      VStack(spacing: 0) {
        HStack(spacing: 2) {
          Text("RPE").bold()
          EffortExplainerButton(kind: .rpe)
          Text(detail ?? selfText("workout.optional"))
          Spacer()
          SelfWarmupToggle(store: store, row: row)
        }
        Text(store.ledger.label(move.id) + " · " + number)
      }
    }.font(.caption).foregroundStyle(Color.MeetPR.textSecondary)
  }
}

private struct SelfWarmupToggle: View {
  let store: SelfTrainStore
  let row: SelfSet
  var body: some View {
    Button {
      store.update { $0.edit(row.id) { $0.warmup.toggle() } }
    } label: {
      Text(selfText(row.warmup ? "workout.toWorking" : "workout.toWarmup"))
        .font(.footnote.bold()).padding(.horizontal, 12).frame(minHeight: 32)
        .foregroundStyle(Color.MeetPR.goldText)
        .overlay { Capsule().stroke(Color.MeetPR.gold500) }.frame(minHeight: 44)
    }
  }
}

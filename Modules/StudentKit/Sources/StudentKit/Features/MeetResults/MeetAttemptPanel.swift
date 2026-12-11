import DesignSystem
import SwiftUI

struct MeetAttemptPanel: View {
  @Binding var draft: MeetResultDraft
  @State var index: Int
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    MeetAttemptEditor(
      cell: $draft.cells[index], lightsRecorded: draft.lightsRecorded,
      next: draft.cells.indices.contains(index + 1) ? draft.cells[index + 1] : nil,
      onNext: { index += 1 }, onDone: { dismiss() }
    )
    .id(index)
    .presentationDetents([.height(578), .large])
    .presentationDragIndicator(.visible)
  }
}

private struct MeetAttemptEditor: View {
  @Binding var cell: MeetAttempt
  let lightsRecorded: Bool
  let next: MeetAttempt?
  let onNext: () -> Void
  let onDone: () -> Void
  @State private var input: NumberPadTextInput?
  @AccessibilityFocusState private var focused: Bool

  private var current: NumberPadTextInput {
    input ?? NumberPadTextInput(value: cell.weightKg ?? "", field: .weight)
  }
  private var valid: Bool {
    current.text.isEmpty || MeetResultDraft.weight(current.committedText) != nil
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        HStack {
          Text(title(cell)).font(.title2.bold())
          Spacer()
          Button(action: onDone) { Image(systemName: "xmark").frame(width: 44, height: 44) }
            .accessibilityLabel(meetText(.close))
        }
        Text(meetText(.weight)).font(.caption.bold()).foregroundStyle(.secondary)
        HStack(spacing: 2) {
          Text(current.text).font(.title.bold().monospacedDigit())
          Rectangle().fill(Color.MeetPR.gold500).frame(width: 2, height: 27)
          Spacer()
        }
        .padding(.horizontal, 16).frame(minHeight: 60)
        .overlay {
          RoundedRectangle(cornerRadius: 10).strokeBorder(Color.MeetPR.gold500, lineWidth: 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(meetText(.weight)).accessibilityValue(current.text)
        .accessibilityFocused($focused)
        if !valid {
          Text(meetText(.weightHint)).font(.caption).foregroundStyle(Color.MeetPR.goldText)
        }
        if lightsRecorded {
          Text(meetText(.lights)).font(.subheadline.bold())
          HStack(spacing: 6) {
            ForEach(0..<3) { position in
              let light = Array(cell.lights ?? "www")[position]
              let label = meetText([.left, .center, .right][position])
              Button {
                var lights = Array(cell.lights ?? "www")
                lights[position] = light == "w" ? "r" : "w"
                cell.lights = String(lights)
                cell.good = lights.filter { $0 == "w" }.count >= 2
              } label: {
                VStack {
                  MeetLight(white: light == "w", size: 48)
                  Text(label).font(.caption)
                }.frame(maxWidth: .infinity, minHeight: 68)
              }.accessibilityValue(meetText(light == "w" ? .white : .red))
            }
          }.padding(.vertical, 8).background(Color.MeetPR.surfaceKey, in: .rect(cornerRadius: 16))
        } else {
          Picker(
            meetText(.results),
            selection: Binding(
              get: { cell.good ?? true },
              set: {
                cell.good = $0
                if (cell.lights?.filter { $0 == "w" }.count ?? 3 >= 2) != $0 {
                  cell.lights = $0 ? "www" : "rrr"
                }
              })
          ) {
            Text(meetText(.good)).tag(true)
            Text(meetText(.failed)).tag(false)
          }.pickerStyle(.segmented)
        }
        HStack(spacing: 8) {
          MeetPRDigitGrid(field: .weight) { digit in
            update { $0.append(digit) }
          } onDelete: {
            update { $0.deleteLast() }
          }
          VStack(spacing: 8) {
            if let next {
              Button(action: onNext) {
                VStack {
                  Text(meetText(.next)).bold()
                  Text(title(next)).font(.caption)
                }.frame(maxWidth: .infinity, minHeight: 108)
                  .background(Color.MeetPR.bgStack, in: .rect(cornerRadius: 12))
              }.disabled(!valid)
            }
            Button(action: onDone) {
              Text(meetText(.done)).bold().frame(maxWidth: .infinity, minHeight: 108)
                .background(MeetStyle.ink, in: .rect(cornerRadius: 12)).foregroundStyle(.white)
            }.disabled(!valid)
          }.containerRelativeFrame(.horizontal, count: 4, spacing: 12)
        }
      }.padding()
    }
    .buttonStyle(.plain)
    .onAppear { focused = true }
  }

  private func title(_ cell: MeetAttempt) -> String {
    cell.lift.studentDisplayName + " · " + meetText(MeetAttemptsGrid.headings[cell.attemptNo - 1])
  }

  private func update(_ apply: (inout NumberPadTextInput) -> Void) {
    var value = current
    apply(&value)
    input = value
    cell.weightKg = value.committedText.isEmpty ? nil : value.committedText
  }
}

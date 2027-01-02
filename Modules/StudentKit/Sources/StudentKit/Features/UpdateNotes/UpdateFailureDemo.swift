import DesignSystem
import SwiftUI

struct UpdateFailureDemo: View {
  let progress: Double
  private var checked: Bool { progress >= 0.2 }
  private var editing: Bool { (0.24..<0.78).contains(progress) }
  private var digits: String { progress < 0.42 ? "" : progress < 0.52 ? "1" : "12" }
  private var name: String { StudentStrings.localized(.failurePullUp) }
  private var slide: Double {
    updateEase(progress, 0.24, 0.29) - updateEase(progress, 0.78, 0.83)
  }

  var body: some View {
    ZStack(alignment: .topLeading) {
      Color.MeetPR.bgBase
      VStack(alignment: .leading, spacing: 14) {
        HStack(spacing: 8) {
          Text(name).font(.MeetPR.body(size: 20, weight: .semibold))
          Text(checked ? "1/3" : "0/3").font(.MeetPR.mono(size: 14, weight: .medium))
            .foregroundStyle(Color.MeetPR.goldText)
        }.frame(height: 24)
        VStack(spacing: 0) {
          ForEach(1...3, id: \.self) { number in
            if number > 1 { Divider() }
            FailureDemoRow(
              number: number, checked: checked && number == 1,
              editing: editing && number == 1, digits: number == 1 ? digits : "",
              current: !editing && number == (checked ? 2 : 1))
          }
        }
        .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 12))
      }
      .padding(.horizontal, 16).padding(.top, 18).offset(y: -56 * slide)
      MeetPRNumberPad(
        field: .reps, text: "", contextText: StudentStrings.replacing(.loadTypeSet, values: ["1"]),
        unit: nil, onTextCommit: { _ in }, onCancel: {},
        allDayActions: MeetPRAllDayPadActions(
          exerciseName: name, doneTitle: StudentStrings.localized(.allDayDone),
          effortField: .rpe, effortText: { "" }, onPickEffort: { _ in },
          onAdd: {}, onFillUp: {}, onFillDown: {}, onDone: {})
      )
      .environment(\.numberPadDemoKey, demoKey)
      .frame(width: 393)
      .scaleEffect(x: 1, y: 0.92, anchor: .bottom)
      .frame(maxHeight: .infinity, alignment: .bottom)
      .offset(y: 390 * (1 - slide))
      if (0.14..<0.22).contains(progress) {
        Circle().fill(Color.MeetPR.gold500.opacity(0.35)).frame(width: 34, height: 34)
          .position(x: 40, y: 82)
      }
    }
    .foregroundStyle(Color.MeetPR.textPrimary)
    .clipped()
  }

  private var demoKey: String? {
    switch progress {
    case 0.39..<0.45: "1"
    case 0.49..<0.55: "2"
    case 0.72..<0.78: "done"
    default: nil
    }
  }
}

private struct FailureDemoRow: View {
  let number: Int
  let checked: Bool
  let editing: Bool
  let digits: String
  let current: Bool

  var body: some View {
    HStack(spacing: 0) {
      Group {
        if checked {
          Image(systemName: "checkmark").foregroundStyle(Color.MeetPR.inkOnCTAFill)
            .frame(width: 28, height: 28).background(Color.MeetPR.success, in: .circle)
        } else {
          Text(String(number)).frame(width: 28, height: 28)
            .overlay { Circle().strokeBorder(Color.MeetPR.textSecondary, lineWidth: 1.5) }
        }
      }.frame(width: 48)
      if editing {
        HStack(spacing: 8) {
          field(
            StudentStrings.replacing(.loadTypeExtraWeight, values: ["kg"]),
            StudentStrings.localized(.bodyweightShort)
          ).frame(width: 100)
          field(StudentStrings.localized(.setEntrySheet003), digits, active: true)
          field("RPE", "—")
        }.padding(.trailing, 8)
      } else {
        HStack(spacing: 6) {
          Text(StudentStrings.localized(.bodyweightShort))
          if !checked {
            Text("＋ kg").font(.MeetPR.body(size: 13, weight: .semibold))
              .foregroundStyle(Color.MeetPR.goldText).padding(.horizontal, 10).frame(height: 28)
              .overlay { Capsule().strokeBorder(Color.MeetPR.gold500) }
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
        FailureRepsValue(count: Int(digits), recorded: checked, current: current, animated: false)
          .frame(width: 82, alignment: .leading)
        Text("RPE —").font(.MeetPR.body(size: 13)).foregroundStyle(Color.MeetPR.textSecondary)
          .frame(width: 60)
      }
      Image(systemName: "video").frame(width: 40, height: 40)
        .background(Color.MeetPR.bgBase, in: .circle).frame(width: 56)
    }
    .font(.MeetPR.body(size: 15, weight: .semibold))
    .lineLimit(1).minimumScaleFactor(0.55)
    .frame(height: editing ? 74 : 54)
    .background(editing ? Color.MeetPR.goldRGB.opacity(0.10) : Color.clear)
  }

  private func field(_ title: String, _ value: String, active: Bool = false) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 3) {
        Text(title).font(.MeetPR.body(size: 11))
        if active { FailureCapsule(compact: true) }
      }
      HStack(spacing: 0) {
        Text(value)
        if active && value.isEmpty { Color.MeetPR.gold500.frame(width: 2, height: 20) }
      }
      .padding(.horizontal, 8)
      .frame(maxWidth: .infinity, alignment: .leading).frame(height: 38)
      .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 8))
      .overlay {
        RoundedRectangle(cornerRadius: 8).strokeBorder(
          active ? Color.MeetPR.gold500 : Color.MeetPR.borderDefault, lineWidth: 1.5)
      }
    }
  }
}

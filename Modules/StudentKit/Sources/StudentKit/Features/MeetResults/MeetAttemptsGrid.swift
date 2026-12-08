import CoreModels
import DesignSystem
import SwiftUI

struct MeetAttemptsGrid: View {
  let attempts: [MeetAttempt]
  let lightsRecorded: Bool
  var onSelect: ((Int) -> Void)?
  static let headings: [MeetCopy] = [.first, .second, .third]

  var body: some View {
    let best = MeetScoring.best(attempts)
    Grid(horizontalSpacing: 6, verticalSpacing: 7) {
      GridRow {
        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
        ForEach(Self.headings, id: \.self) {
          Text(meetText($0)).font(.caption).foregroundStyle(.secondary)
        }
      }
      ForEach(LiftFamily.allCases, id: \.self) { lift in
        GridRow {
          Text(lift.studentDisplayName).font(.subheadline.bold())
          ForEach(1...3, id: \.self) { number in
            if let index = attempts.firstIndex(where: { $0.lift == lift && $0.attemptNo == number })
            {
              let attempt = attempts[index]
              let label = MeetAttemptCell(
                attempt: attempt, lightsRecorded: lightsRecorded,
                isBest: attempt.successful && attempt.weightKg.flatMap(Double.init) == best[lift])
              if let onSelect {
                Button {
                  onSelect(index)
                } label: {
                  label
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                  "\(lift.studentDisplayName) · \(meetText(Self.headings[number-1]))"
                )
                .accessibilityValue(label.accessibleValue)
              } else {
                label
              }
            }
          }
        }
      }
    }
  }
}

private struct MeetAttemptCell: View {
  let attempt: MeetAttempt
  let lightsRecorded: Bool
  let isBest: Bool

  var accessibleValue: String {
    let result = attempt.weightKg.map { _ in meetText(attempt.successful ? .good : .failed) }
    let lights =
      lightsRecorded
      ? attempt.lights?.map { meetText($0 == "w" ? .white : .red) }.joined(separator: ", ") : nil
    return [MeetStyle.kg(attempt.weightKg), result, lights].compactMap { $0 }.joined(
      separator: ", ")
  }

  var body: some View {
    let failed = attempt.weightKg != nil && !attempt.successful
    VStack(spacing: 5) {
      Text(MeetStyle.kg(attempt.weightKg))
        .font(.body.bold().monospacedDigit()).strikethrough(failed)
        .foregroundStyle(failed ? Color.secondary : Color.MeetPR.textPrimary)
      if lightsRecorded, let lights = attempt.lights {
        MeetLights(lights: lights)
      }
    }
    .frame(maxWidth: .infinity, minHeight: 44)
    .background(isBest ? MeetStyle.warm : Color.MeetPR.bgInset, in: .rect(cornerRadius: 9))
    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.MeetPR.borderDefault) }
  }
}

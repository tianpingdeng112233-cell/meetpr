import CoreModels
import DesignSystem
import SwiftUI

struct MeetAttemptsGrid: View {
  let event: MeetEvent
  let attempts: [MeetAttempt]
  let lightsRecorded: Bool
  var onSelect: ((MeetAttempt) -> Void)?
  static let headings: [MeetCopy] = [.first, .second, .third]

  var body: some View {
    let best = MeetScoring.best(attempts)
    VStack(spacing: 7) {
      MeetAttemptRow(showsLift: event == .threeLift) {
        ForEach(Self.headings, id: \.self) {
          Text(meetText($0)).font(.caption).foregroundStyle(.secondary)
            .frame(minWidth: 0, maxWidth: .infinity)
        }
      }
      ForEach(event.lifts, id: \.self) { lift in
        MeetAttemptRow(showsLift: event == .threeLift, lift: lift) {
          ForEach(1...3, id: \.self) { number in
            if let index = attempts.firstIndex(where: { $0.lift == lift && $0.attemptNo == number })
            {
              let attempt = attempts[index]
              let label = MeetAttemptCell(
                attempt: attempt, lightsRecorded: lightsRecorded,
                isBest: attempt.successful && attempt.weightKg.flatMap(Double.init) == best[lift])
              if let onSelect {
                Button {
                  onSelect(attempt)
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
            } else {
              Color.clear.frame(height: 0)
            }
          }
        }
      }
    }
  }
}

private struct MeetAttemptRow<Cells: View>: View {
  let showsLift: Bool
  var lift: LiftFamily?
  @ViewBuilder let cells: Cells

  var body: some View {
    HStack(spacing: 6) {
      if showsLift {
        // Reserve the widest localized lift name, including in the heading row.
        ZStack {
          ForEach(LiftFamily.allCases, id: \.self) { family in
            Text(family.studentDisplayName)
          }
        }
        .hidden()
        .frame(height: lift == nil ? 0 : nil)
        .overlay {
          if let lift { Text(lift.studentDisplayName) }
        }
        .font(.subheadline.bold())
        .fixedSize()
      }
      cells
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
    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 44)
    .background(isBest ? MeetStyle.warm : Color.MeetPR.bgInset, in: .rect(cornerRadius: 9))
    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.MeetPR.borderDefault) }
  }
}

import CoreModels
import DesignSystem
import SwiftUI

struct E1RMConversionPage: View {
  let unit: UnitPreference
  @State private var weight = "100"
  @State private var reps = 5
  @State private var effort = 8.0
  @Environment(\.locale) private var locale

  var body: some View {
    let kilograms = Double(weight.replacing(",", with: ".")) ?? 0
    let result = E1RMConversion(weightKg: kilograms, reps: reps, effort: effort)
    ScrollView {
      VStack(alignment: .leading, spacing: MeetPRSpacing.space3) {
        HStack(spacing: MeetPRSpacing.space4) {
          VStack {
            Text(StudentStrings.localized(.conversionWeight) + " (kg)").font(.caption)
            HStack {
              Button {
                stepWeight(kilograms, by: -2.5)
              } label: {
                Image(systemName: "minus")
              }
              TextField("kg", text: $weight)
                .multilineTextAlignment(.center)
                #if os(iOS)
                  .keyboardType(.decimalPad)
                #endif
              Button {
                stepWeight(kilograms, by: 2.5)
              } label: {
                Image(systemName: "plus")
              }
            }
          }
          VStack {
            Text(StudentStrings.localized(.conversionReps)).font(.caption)
            HStack {
              Button {
                reps -= 1
              } label: {
                Image(systemName: "minus")
              }.disabled(reps <= 1)
              Text(reps.formatted()).frame(maxWidth: .infinity)
              Button {
                reps += 1
              } label: {
                Image(systemName: "plus")
              }.disabled(reps >= 12)
            }
          }
        }
        .padding(MeetPRSpacing.space3)
        .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: MeetPRRadius.control))
        Text("RPE").font(.caption)
        HStack(spacing: MeetPRSpacing.point2) {
          ForEach(RPETable.efforts.reversed(), id: \.self) { value in
            Button {
              effort = value
            } label: {
              Text(CycleOutlook.number(value)).font(.caption.monospacedDigit())
                .minimumScaleFactor(0.7).lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.minimumHitTarget)
                .background(
                  value == effort ? Color.MeetPR.goldRGB.opacity(0.24) : Color.MeetPR.surfaceCard,
                  in: .rect(cornerRadius: MeetPRRadius.control))
            }
            .accessibilityAddTraits(value == effort ? .isSelected : [])
          }
        }
        VStack(alignment: .leading, spacing: MeetPRSpacing.space2) {
          Text("e1RM").font(.caption)
          HStack(alignment: .firstTextBaseline) {
            Text(
              result.estimateKg.map { value in
                let factor =
                  unit == .kg ? 1 : NSDecimalNumber(decimal: UnitDisplay.lbPerKg).doubleValue
                return (value * factor).formatted(
                  .number.precision(.fractionLength(1)).locale(locale))
              } ?? "—"
            ).font(.largeTitle.bold().monospacedDigit())
            Text(UnitDisplay.weightUnitSuffix(unit))
          }
          HStack {
            Text("\(weight) kg ÷")
            Text(CycleOutlook.number((result.percent * 10).rounded() / 10) + "%")
              .bold().padding(.horizontal, MeetPRSpacing.space2)
              .background(Color.MeetPR.goldRGB.opacity(0.24), in: .capsule)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(MeetPRSpacing.space4)
        .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: MeetPRRadius.card))
        RPETableGrid(unit: unit, selectedRow: result.row, selectedEffort: result.column)
      }
      .buttonStyle(.plain)
      .padding(MeetPRSpacing.pageHorizontal)
    }
    .scrollDismissesKeyboard(.interactively)
    .foregroundStyle(Color.MeetPR.textPrimary)
    .background(Color.MeetPR.bgBase)
    .navigationTitle(StudentStrings.localized(.conversionTitle))
    #if os(iOS)
      .toolbar(.visible, for: .navigationBar).navigationBarTitleDisplayMode(.inline)
    #endif
  }

  private func stepWeight(_ value: Double, by step: Double) {
    weight = max(0, (value.isFinite ? value : 0) + step)
      .formatted(.number.grouping(.never).precision(.fractionLength(0...2)).locale(locale))
  }
}

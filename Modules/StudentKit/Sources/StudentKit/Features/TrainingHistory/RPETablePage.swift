import CoreModels
import DesignSystem
import SwiftUI

struct RPETableSnapshot: Sendable {
  let e1RM: [LiftFamily: Double]
  let unit: UnitPreference
  let defaultFamily: LiftFamily
}

struct RPETablePage: View {
  private let loadSnapshot: @MainActor () async throws -> RPETableSnapshot

  init(model: ProgressDataModel, hidesEmptyPicker: Bool = false) {
    self.hidesEmptyPicker = hidesEmptyPicker
    loadSnapshot = { try await model.rpeTableSnapshot() }
  }

  init(snapshot: RPETableSnapshot) {
    loadSnapshot = { snapshot }
  }
  @State private var snapshot: RPETableSnapshot?
  @State private var family: LiftFamily? = .squat
  @State private var failed = false
  var hidesEmptyPicker = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: MeetPRSpacing.space3) {
        if !hidesEmptyPicker || snapshot?.e1RM.isEmpty == false {
          Picker(StudentStrings.localized(.rpeTableTitle), selection: $family) {
            ForEach(CycleOutlook.families, id: \.self) { lift in
              Text(lift.studentDisplayName).tag(Optional(lift))
            }
            Text("%").tag(Optional<LiftFamily>.none)
          }
          .pickerStyle(.segmented)
        }
        if let snapshot {
          let value = family.flatMap { snapshot.e1RM[$0] }
          HStack(alignment: .firstTextBaseline, spacing: MeetPRSpacing.space2) {
            Text(RPETable.headerText(e1RM: value, unit: snapshot.unit))
              .font(.MeetPR.display(size: MeetPRFontMetrics.size30, weight: .extraBold))
            Text(value == nil ? "1RM" : "e1RM · \(UnitDisplay.weightUnitSuffix(snapshot.unit))")
              .font(.caption).foregroundStyle(Color.MeetPR.textMuted)
          }
          RPETableGrid(e1RM: value, unit: snapshot.unit)
        } else if failed {
          ProgressRetryRow { Task { await load() } }
        } else {
          ProgressView().frame(maxWidth: .infinity)
        }
      }
      .padding(MeetPRSpacing.pageHorizontal)
    }
    .foregroundStyle(Color.MeetPR.textPrimary)
    .background(Color.MeetPR.bgBase)
    .navigationTitle(StudentStrings.localized(.rpeTableTitle))
    #if os(iOS)
      .toolbar(.visible, for: .navigationBar)
      .navigationBarTitleDisplayMode(.inline)
    #endif
    .task { await load() }
  }

  private func load() async {
    failed = false
    do {
      let result = try await loadSnapshot()
      if snapshot == nil { family = result.defaultFamily }
      snapshot = result
    } catch { if !error.isTaskCancellation { failed = true } }
  }
}

struct RPETableGrid: View {
  var e1RM: Double?
  let unit: UnitPreference
  var selectedRow: Int?
  var selectedEffort: Double?
  @ScaledMetric(relativeTo: .caption) private var width = 56.0
  @ScaledMetric(relativeTo: .caption) private var height = 34.0
  @State private var visibleEffort: Double?

  var body: some View {
    let values = RPETable.values(e1RM: e1RM, unit: unit)
    HStack(spacing: MeetPRSpacing.zero) {
      column([StudentStrings.localized(.rpeTableReps)] + (1...12).map(String.init), effort: nil)
      ScrollView(.horizontal) {
        HStack(spacing: MeetPRSpacing.zero) {
          ForEach(RPETable.efforts.indices, id: \.self) { index in
            let effort = RPETable.efforts[index]
            column(["@" + CycleOutlook.number(effort)] + values.map { $0[index] }, effort: effort)
              .id(effort)
          }
        }
        .scrollTargetLayout()
      }
      .scrollIndicators(.hidden)
      .scrollPosition(id: $visibleEffort, anchor: .center)
      .onChange(of: selectedEffort, initial: true) { _, effort in visibleEffort = effort }
    }
  }

  private func column(_ values: [String], effort: Double?) -> some View {
    VStack(spacing: MeetPRSpacing.zero) {
      ForEach(values.indices, id: \.self) { row in
        let rowSelected = row == selectedRow
        let columnSelected = effort != nil && effort == selectedEffort
        Text(values[row])
          .font(.caption.monospacedDigit())
          .foregroundStyle(
            rowSelected && columnSelected
              ? Color.MeetPR.bgBase
              : (effort == nil || row == 0 ? Color.MeetPR.textMuted : Color.MeetPR.textSecondary)
          )
          .frame(width: width, height: height)
          .background {
            if rowSelected && columnSelected {
              Color.MeetPR.goldText
            } else if rowSelected || columnSelected {
              Color.MeetPR.goldRGB.opacity(0.18)
            } else {
              row > 0 && row.isMultiple(of: 2) ? Color.MeetPR.bgStack : Color.MeetPR.bgBase
            }
          }
      }
    }
  }
}

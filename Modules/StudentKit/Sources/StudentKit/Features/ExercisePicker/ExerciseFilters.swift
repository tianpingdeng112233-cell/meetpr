import CoreModels
import DesignSystem
import SwiftUI

private let quickEquipment: [Equipment] = [.barbell, .dumbbell, .machine, .cable]

struct ExerciseFilterBar: View {
  @Binding var state: ExercisePickerState
  let open: () -> Void

  var body: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        Button(action: open) {
          HStack(spacing: 5) {
            Image(systemName: "line.3.horizontal.decrease")
            Text(ExercisePickerCopy.filter.text)
          }.padding(.horizontal, 14).frame(minHeight: 34).pickerCapsule()
        }
        if let pattern = state.pattern {
          chip(pattern.rawValue, active: true) { state.pattern = nil }
        }
        if let equipment = state.equipment, !quickEquipment.contains(equipment) {
          chip(equipment.rawValue, active: true) { state.equipment = nil }
        }
        ForEach(quickEquipment, id: \.self) { equipment in
          let active = state.equipment == equipment
          chip(equipment.rawValue, active: active) { state.equipment = active ? nil : equipment }
        }
      }.font(.MeetPR.body(size: 14, weight: .semibold))
        .padding(.horizontal, 18).padding(.bottom, 8)
    }.scrollIndicators(.hidden)
  }

  private func chip(_ key: String, active: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 5) {
        Text(ExercisePickerCopy.localized(key))
        if active { Image(systemName: "xmark").font(.caption2) }
      }.padding(.horizontal, 14).frame(minHeight: 34)
        .background(active ? Color.MeetPR.workoutAction : Color.MeetPR.surfaceCard, in: .capsule)
        .overlay {
          Capsule().strokeBorder(active ? Color.MeetPR.gold500 : Color.MeetPR.borderSubtle)
        }
    }.accessibilityAddTraits(active ? .isSelected : [])
  }
}

struct ExerciseFilters: View {
  @Binding var state: ExercisePickerState
  let catalog: ExercisePickerCatalog
  let matches: Set<UUID>
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let result = catalog.results(for: state, searchIDs: matches)
    let available = result.count(.all) > 0
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        HStack {
          Button(ExercisePickerCopy.reset.text) { state.clearFilters() }
            .disabled(!state.filtered)
          Spacer()
          Text(ExercisePickerCopy.filter.text).font(.headline)
          Spacer()
          Button(ExercisePickerCopy.done.text) { finish(result) }
        }.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
        section(
          .equipment, all: .allEquipment,
          options: quickEquipment + [
            .bodyweight, .band, .kettlebell, .specialtyBar, .other,
          ], selection: $state.equipment)
        section(
          .pattern, all: .allPatterns,
          options: [
            .squat, .hipHinge, .horizontalPush, .verticalPush, .horizontalPull, .verticalPull,
            .warmUp, .other,
          ], selection: $state.pattern)
        Button {
          finish(result)
        } label: {
          Text(buttonTitle(result)).font(.headline)
            .frame(maxWidth: .infinity, minHeight: 52).pickerCapsule(active: available)
        }.disabled(!available).padding(.top, 8)
      }.padding(.horizontal, 18).padding(.vertical, 22)
    }.background(Color.MeetPR.bgBase.ignoresSafeArea())
      .buttonStyle(.plain).foregroundStyle(Color.MeetPR.textPrimary)
      .presentationDetents([.height(534), .large]).presentationDragIndicator(.visible)
  }

  private func finish(_ result: ExercisePickerResults) {
    state.showAllIfNeeded(result)
    dismiss()
  }

  private func buttonTitle(_ result: ExercisePickerResults) -> String {
    if result.offersAll { return ExercisePickerCopy.elsewhere.counted(result.count(.all)) }
    if result.rows.isEmpty { return ExercisePickerCopy.noneFiltered.text }
    return ExercisePickerCopy.show.counted(result.rows.count)
  }

  private func section<Option: RawRepresentable & Hashable>(
    _ title: ExercisePickerCopy, all: ExercisePickerCopy, options: [Option],
    selection: Binding<Option?>
  ) -> some View where Option.RawValue == String {
    VStack(alignment: .leading, spacing: 10) {
      Text(title.text).font(.subheadline.bold()).foregroundStyle(Color.MeetPR.textSecondary)
      FilterLayout {
        ForEach([nil] + options.map(Optional.some), id: \.self) { value in
          let active = value == selection.wrappedValue
          Button {
            selection.wrappedValue = value
          } label: {
            Text(value.map { ExercisePickerCopy.localized($0.rawValue) } ?? all.text)
              .font(.MeetPR.body(size: 15, weight: .semibold))
              .foregroundStyle(active ? Color.MeetPR.workoutActionText : Color.MeetPR.textPrimary)
              .padding(.horizontal, 15).frame(minHeight: 42)
              .background(
                active ? Color.MeetPR.workoutAction : Color.MeetPR.surfaceCard,
                in: .rect(cornerRadius: 10)
              )
              .overlay {
                RoundedRectangle(cornerRadius: 10)
                  .strokeBorder(active ? Color.MeetPR.gold500 : Color.MeetPR.borderSubtle)
              }
          }.accessibilityAddTraits(active ? .isSelected : [])
        }
      }
    }
  }
}

private struct FilterLayout: Layout {
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    arrange(proposal.width ?? 320, subviews, origin: nil)
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
    cache: inout ()
  ) {
    _ = arrange(bounds.width, subviews, origin: bounds.origin)
  }

  private func arrange(_ width: CGFloat, _ views: Subviews, origin: CGPoint?) -> CGSize {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var height: CGFloat = 0
    for view in views {
      let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
      if x > 0 && x + size.width > width {
        y += height + 8
        height = 0
        x = 0
      }
      if let origin {
        view.place(at: CGPoint(x: x + origin.x, y: y + origin.y), proposal: ProposedViewSize(size))
      }
      x += size.width + 8
      height = max(height, size.height)
    }
    return CGSize(width: width, height: y + height)
  }
}

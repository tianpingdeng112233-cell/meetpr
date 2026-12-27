import CoreModels
import DesignSystem
import SwiftUI

struct ExerciseRail: View {
  let result: ExercisePickerResults
  let frequent: Bool
  @Binding var category: ExerciseCategory?
  private static let sections: [(title: ExercisePickerCopy, categories: [ExerciseCategory])] = [
    (.secLifts, [.lift(.squat), .lift(.bench), .lift(.deadlift)]),
    (
      .secLower,
      [.quad, .glute, .hamstring, .adductor, .hip, .hipFlexor, .calf, .tibialis]
        .map(ExerciseCategory.muscle)
    ),
    (.secPush, [.chest, .shoulder, .triceps].map(ExerciseCategory.muscle)),
    (.secPull, [.back, .biceps, .trap, .forearm, .grip].map(ExerciseCategory.muscle)),
    (.secCore, [.core, .mobility, .cardio].map(ExerciseCategory.muscle)),
  ]

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        if frequent { item(.frequent) }
        item(.all)
        ForEach(Self.sections.indices, id: \.self) { index in
          Text(Self.sections[index].title.text)
            .font(.MeetPR.body(size: 12)).foregroundStyle(Color.MeetPR.textMuted)
            .padding(.leading, 15).padding(.top, 18).padding(.bottom, 7)
          ForEach(Self.sections[index].categories, id: \.self) { value in item(value) }
        }
      }
    }.scrollIndicators(.hidden).frame(width: 128)
      // A fixed column. Beyond this a category wraps to one character per line.
      .dynamicTypeSize(...DynamicTypeSize.xLarge)
  }

  private func item(_ value: ExerciseCategory) -> some View {
    let active = value == result.category
    // All and Frequent keep their totals; only a real category shows how many are picked there.
    let selected = value == .all || value == .frequent ? 0 : result.selectedCount(value)
    return Button {
      category = value
    } label: {
      HStack(spacing: 2) {
        Text(value.title).font(.MeetPR.body(size: 15.5, weight: active ? .semibold : .regular))
          .tracking(0.3).fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        if selected > 0 {
          Text(String(selected)).font(.MeetPR.mono(size: 11, weight: .bold))
            .foregroundStyle(.white).padding(.horizontal, 4).frame(minWidth: 18, minHeight: 18)
            .background(Color.MeetPR.gold500, in: .capsule)
            .accessibilityLabel(ExercisePickerCopy.added.text + " " + String(selected))
        } else {
          Text(String(result.count(value))).font(.MeetPR.body(size: 12.5, weight: .semibold))
            .foregroundStyle(active ? Color.MeetPR.goldText : Color.MeetPR.textMuted)
        }
      }
      .foregroundStyle(active ? Color.MeetPR.goldText : Color.MeetPR.textPrimary)
      .padding(.leading, 15).padding(.trailing, 12).frame(minHeight: 54)
      .background(active ? Color.MeetPR.surfaceCard : .clear)
      .overlay(alignment: .leading) {
        if active { Color.MeetPR.gold500.frame(width: 3) }
      }
      .overlay(alignment: .bottom) { if !active { Color.MeetPR.borderDefault.frame(height: 1) } }
      .contentShape(.rect)
    }.accessibilityAddTraits(active ? .isSelected : [])
  }
}

struct ExercisePickerRow: View {
  let exercise: Exercise
  let frequency: Int
  let restriction: ExercisePickerRestriction?
  let selected: Bool
  let toggle: () -> Void

  private var subtitle: String {
    if let restriction { return restriction.subtitle }
    let equipment = exercise.equipment.map { ExercisePickerCopy.localized($0.rawValue) }
    var parts = equipment.isEmpty ? [] : [StudentStrings.listSeparated(equipment)]
    let patterns = exercise.movementPattern.filter { $0 != .warmUp && $0 != .other }
    if !patterns.isEmpty {
      parts.append(
        StudentStrings.listSeparated(
          patterns.map {
            ExercisePickerCopy.localized($0.rawValue)
          }))
    }
    if frequency > 0 { parts.append(ExercisePickerCopy.timesDone.counted(frequency)) }
    return parts.joined(separator: " · ")
  }

  var body: some View {
    Button(action: toggle) {
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 2) {
          Text(StudentExerciseName.display(exercise))
            .tracking(0.7).font(.MeetPR.body(size: 16, weight: .semibold))
            .foregroundStyle(
              restriction == nil ? Color.MeetPR.textPrimary : Color.MeetPR.textDisabled)
          Text(subtitle).tracking(0.2).font(.MeetPR.body(size: 13))
            .foregroundStyle(
              restriction == nil ? Color.MeetPR.textSecondary : Color.MeetPR.textDisabled)
        }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        if restriction == nil {
          ZStack {
            if selected {
              Circle().fill(Color.MeetPR.gold500)
              Image(systemName: "checkmark").font(.footnote.bold()).foregroundStyle(.white)
            } else {
              Circle().strokeBorder(Color.MeetPR.borderStrong, lineWidth: 1.3)
            }
          }.frame(width: 25, height: 25).accessibilityHidden(true)
        }
      }.padding(.vertical, 10).padding(.horizontal, 14)
        .frame(minHeight: 64)
        .background(selected && restriction == nil ? Color.MeetPR.gold500.opacity(0.05) : .clear)
        .overlay(alignment: .bottom) { Color.MeetPR.borderSubtle.frame(height: 1) }.contentShape(
          .rect)
    }.accessibilityAddTraits(selected && restriction == nil ? .isSelected : [])
  }
}

struct ExerciseTray: View {
  let selected: [Exercise]
  let emptyAction: String
  let actionTitle: (Int) -> String
  let remove: (UUID) -> Void
  let onComplete: ([Exercise]) -> Void

  var body: some View {
    VStack(spacing: 10) {
      if !selected.isEmpty {
        ScrollView(.horizontal) {
          HStack(spacing: 8) {
            ForEach(selected) { exercise in
              Button {
                remove(exercise.id)
              } label: {
                HStack(spacing: 6) {
                  Text(StudentExerciseName.display(exercise))
                  Image(systemName: "xmark").font(.caption2)
                }.font(.MeetPR.body(size: 13, weight: .semibold))
                  .foregroundStyle(Color.MeetPR.goldText)
                  .padding(.horizontal, 12).frame(minHeight: 34)
                  .background(Color.MeetPR.gold500.opacity(0.1), in: .capsule)
              }.accessibilityHint(StudentStrings.localized(.addedRemove))
            }
          }.padding(.horizontal, 18)
        }.scrollIndicators(.hidden)
      }
      Button {
        onComplete(selected)
      } label: {
        Text(selected.isEmpty ? emptyAction : actionTitle(selected.count))
          .font(.MeetPR.body(size: 17, weight: .bold))
          .frame(maxWidth: .infinity, minHeight: 56).pickerCapsule(active: !selected.isEmpty)
      }.disabled(selected.isEmpty).padding(.horizontal, 18)
    }.padding(.top, 12).padding(.bottom, 4).overlay(alignment: .top) {
      Color.MeetPR.borderDefault.frame(height: 1)
    }
  }
}

struct ExercisePickerEmpty: View {
  @Binding var state: ExercisePickerState
  let onFeedback: (String?) -> Void

  var body: some View {
    let missing = !state.filtered && !state.search.isEmpty
    VStack(spacing: 16) {
      Image(systemName: "magnifyingglass").font(.title2)
        .foregroundStyle(Color.MeetPR.goldText).frame(width: 64, height: 64)
        .background(Color.MeetPR.gold500.opacity(0.12), in: .circle)
      Text(
        missing
          ? ExercisePickerCopy.none.text.replacing("{q}", with: state.search)
          : ExercisePickerCopy.noneFiltered.text
      ).font(.title3.bold())
      if missing || state.filtered {
        Button {
          if missing { onFeedback(state.search) } else { state.clearFilters() }
        } label: {
          Text(missing ? ExercisePickerCopy.tellUs.text : ExercisePickerCopy.clearFilter.text)
            .font(.headline).padding(.horizontal, 28).frame(minHeight: 50).pickerCapsule()
        }
      }
    }.multilineTextAlignment(.center).padding(.top, 32).padding(.horizontal)
  }
}

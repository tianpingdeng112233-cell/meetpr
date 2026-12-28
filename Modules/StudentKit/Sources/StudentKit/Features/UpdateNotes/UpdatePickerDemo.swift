import DesignSystem
import SwiftUI

struct UpdatePickerDemo: View {
  let progress: Double
  private static let lifts = updateWords(.updateLifts)
  private static let equipment = updateWords(.updateEquipment)

  var body: some View {
    let count = progress < 0.16 || progress >= 0.96 ? 0 : progress < 0.36 ? 1 : 2
    VStack(spacing: 0) {
      UpdatePickerHeader(equipment: Self.equipment)
      HStack(alignment: .top, spacing: 0) {
        UpdateCategories(chosen: count > 0)
        VStack(spacing: 0) {
          ForEach(Self.lifts.indices, id: \.self) { index in
            let lift = Self.lifts[index]
            UpdateExerciseRow(
              name: lift, equipment: Self.equipment.dropFirst(index == 4 ? 2 : 0).first ?? "",
              progress: progress, index: index, checked: index < count)
          }
        }
        .background(Color.MeetPR.surfaceCard)
      }
      .frame(height: 262, alignment: .top)
    }
    .overlay(alignment: .bottom) {
      UpdatePickerFooter(lifts: Array(Self.lifts.prefix(count)), progress: progress)
    }
    .lineLimit(1).minimumScaleFactor(0.65)
  }
}

private struct UpdatePickerHeader: View {
  let equipment: [String]

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Image(systemName: "xmark").frame(width: 44, height: 44)
          .background(Color.MeetPR.surfaceCard, in: .circle)
        Spacer()
        Text(StudentStrings.localized(.updateAdd)).font(.headline)
        Spacer()
        UpdatePill(
          text: StudentStrings.localized(.updateFeedback), symbol: "exclamationmark.bubble",
          selected: true)
      }
      .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
      Label(StudentStrings.localized(.updateSearch), systemImage: "magnifyingglass")
        .foregroundStyle(Color.MeetPR.textMuted).padding(.horizontal, 15)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 15))
        .padding(.horizontal, 16)
      HStack(spacing: 8) {
        UpdatePill(
          text: StudentStrings.localized(.updateFilter), symbol: "line.3.horizontal.decrease",
          selected: true, small: true)
        ForEach(equipment, id: \.self) { item in UpdatePill(text: item, small: true) }
      }
      .fixedSize().padding(.leading, 16).padding(.top, 10).padding(.bottom, 8)
      Text(StudentStrings.localized(.updateTotal))
        .font(.footnote).foregroundStyle(Color.MeetPR.textMuted)
        .padding(.leading, 18).padding(.bottom, 9)
    }
    .frame(width: 393, height: 188, alignment: .topLeading)
  }
}

private struct UpdateCategories: View {
  let chosen: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 3) {
        Text(StudentStrings.localized(.updateFrequent))
        Spacer(minLength: 0)
        Text(verbatim: "13").font(.footnote)
      }
      .bold().foregroundStyle(Color.MeetPR.goldText)
      .padding(.leading, 15).padding(.trailing, 12).frame(height: 53)
      .background(Color.MeetPR.surfaceCard)
      .overlay(alignment: .leading) { Color.MeetPR.gold500.frame(width: 4) }
      HStack(spacing: 3) {
        Text(StudentStrings.localized(.updateAll))
        Spacer(minLength: 0)
        Text(verbatim: "1220").font(.footnote).foregroundStyle(Color.MeetPR.textMuted)
      }
      .padding(.leading, 15).padding(.trailing, 12).frame(height: 53)
      .overlay(alignment: .bottom) { Divider() }
      Text(StudentStrings.localized(.updateCompetition)).font(.caption)
        .foregroundStyle(Color.MeetPR.textMuted).padding(.leading, 15).frame(height: 36)
      HStack {
        Text(StudentStrings.localized(.updateSquats))
        Spacer(minLength: 0)
        Text(verbatim: chosen ? "1" : "42")
          .font(.caption.bold()).foregroundStyle(chosen ? Color.white : Color.MeetPR.textMuted)
          .frame(width: 18, height: 18)
          .background(chosen ? Color.MeetPR.gold500 : .clear, in: .circle)
      }
      .padding(.leading, 15).padding(.trailing, 12).frame(height: 53)
    }
    .frame(width: 126).font(.MeetPR.body(size: 16))
  }
}

private struct UpdateExerciseRow: View {
  let name: String
  let equipment: String
  let progress: Double
  let index: Int
  let checked: Bool

  var body: some View {
    let distance = abs(progress - (index == 0 ? 0.16 : 0.36))
    HStack {
      VStack(alignment: .leading, spacing: 3) {
        Text(name).font(.MeetPR.body(size: 16.5, weight: .bold)).tracking(0.3)
        Text(equipment + " · " + StudentStrings.localized(.updateTimes))
          .font(.footnote).foregroundStyle(Color.MeetPR.textMuted)
      }
      Spacer(minLength: 0)
      Image(systemName: "checkmark").font(.caption.bold())
        .foregroundStyle(checked ? Color.white : .clear)
        .frame(width: 25, height: 25)
        .background(checked ? Color.MeetPR.gold500 : .clear, in: .circle)
        .overlay {
          if !checked { Circle().strokeBorder(Color.MeetPR.borderStrong, lineWidth: 1.4) }
        }
        .scaleEffect(index < 2 ? 1 + 0.18 * max(0, 1 - distance / 0.05) : 1)
        .updateTap(index == 0 ? progress : -1, 0.05, 0.14, 0.2)
        .updateTap(index == 1 ? progress : -1, 0.27, 0.34, 0.4)
    }
    .padding(.horizontal, 14).frame(height: 62)
    .background(Color.MeetPR.gold500.opacity(checked ? 0.06 : 0))
    .overlay(alignment: .bottom) { Divider() }
  }
}

private struct UpdatePickerFooter: View {
  let lifts: [String]
  let progress: Double

  var body: some View {
    let label: StudentStrings.Key =
      lifts.isEmpty ? .updateEmpty : lifts.count == 1 ? .updateSingle : .updateBoth
    VStack(spacing: 9) {
      HStack(spacing: 7) {
        ForEach(lifts, id: \.self) { lift in
          HStack(spacing: 6) {
            Text(lift).font(.footnote.weight(.semibold))
            Image(systemName: "xmark").font(.caption)
          }
          .foregroundStyle(Color.MeetPR.goldText)
          .padding(.horizontal, 11).frame(height: 30)
          .background(Color.MeetPR.goldSoft, in: .capsule)
        }
        Spacer(minLength: 0)
      }
      .frame(height: 30)
      Text(StudentStrings.localized(label))
        .font(.headline)
        .foregroundStyle(lifts.isEmpty ? Color.MeetPR.textDisabled : Color.MeetPR.workoutActionText)
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(
          lifts.isEmpty ? Color.MeetPR.surfaceRaised : Color.MeetPR.workoutAction, in: .capsule
        )
        .overlay {
          if !lifts.isEmpty { Capsule().strokeBorder(Color.MeetPR.gold500, lineWidth: 1.5) }
        }
        .scaleEffect(1 - 0.03 * max(0, 1 - abs(progress - 0.76) / 0.05))
        .updateTap(progress, 0.62, 0.74, 0.82)
    }
    .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 12)
    .background(Color.MeetPR.bgBase)
    .overlay(alignment: .top) { Divider() }
  }
}

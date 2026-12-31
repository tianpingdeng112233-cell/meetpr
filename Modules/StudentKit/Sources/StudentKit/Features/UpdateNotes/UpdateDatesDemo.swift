import DesignSystem
import SwiftUI

struct UpdateDatesDemo: View {
  let progress: Double

  var body: some View {
    let open = updateEase(progress, 0.2, 0.25) - updateEase(progress, 0.9, 0.94)
    ZStack(alignment: .top) {
      UpdateTrainingDay(progress: progress)
      Color.MeetPR.surfaceFocus.opacity(0.22 * open)
      UpdateCalendar(progress: progress)
        .scaleEffect(0.86 + 0.14 * open, anchor: UnitPoint(x: 0.64, y: 0.23))
        .opacity(open)
        .padding(8)
    }
    .lineLimit(1)
    .minimumScaleFactor(0.75)
  }
}

struct UpdateTrainingDay: View {
  var skipProgress: Double?
  let progress: Double

  var body: some View {
    let hold = updateEase(progress, 0.1, 0.17) - updateEase(progress, 0.22, 0.26)
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 11) {
        Text(verbatim: skipProgress == nil ? "W2" : "W3").font(
          .MeetPR.body(size: 31, weight: .bold))
        Label(StudentStrings.localized(.updateCycle), systemImage: "chevron.right")
          .environment(\.layoutDirection, .rightToLeft)
          .font(.MeetPR.body(size: 14, weight: .semibold))
          .foregroundStyle(Color.MeetPR.goldText).padding(.vertical, 6).padding(.horizontal, 12)
          .background(Color.MeetPR.goldSoft, in: .capsule)
      }
      HStack(spacing: 0) {
        Image(systemName: "chevron.left")
        let days = updateWords(.updateWeek)
        ForEach(days.indices, id: \.self) { offset in
          let weekday = days[offset]
          VStack(spacing: 7) {
            Text(weekday).font(.caption).foregroundStyle(Color.MeetPR.textMuted)
            UpdateDateCircle(
              day: (skipProgress == nil ? 14 : 21) + offset, strip: true,
              selected: offset == (skipProgress == nil ? 4 : 2),
              pending: offset == 2 && (skipProgress ?? 0) >= 0.62
            )
            .scaleEffect(offset == 4 ? 1 + 0.15 * hold : 1)
            .updateTap(offset == 4 ? progress : 0, 0.02, 0.09, 0.21)
          }
          .frame(maxWidth: .infinity)
        }
        Image(systemName: "chevron.right")
      }
      .padding(.top, 22).padding(.bottom, 26)
      HStack {
        Text(StudentStrings.localized(.updateExercises))
          .font(.MeetPR.body(size: skipProgress == nil ? 18 : 15, weight: .bold))
        if let skipProgress {
          Spacer()
          if skipProgress >= 0.62 {
            UpdatePill(
              text: StudentStrings.replacing(
                .skipPending, values: [StudentStrings.localized(.exerciseCoach)]),
              symbol: "clock", selected: true, small: true)
            UpdatePill(text: StudentStrings.localized(.skipWithdraw), small: true)
          } else {
            UpdatePill(
              text: StudentStrings.localized(.skipRequest), symbol: "forward.end", small: true
            )
            .updateTap(skipProgress, 0.02, 0.1, 0.16)
          }
        }
      }
      .padding(.bottom, 14)
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 8) {
          Text(updateWords(.updateMoves).first ?? "").font(.MeetPR.body(size: 20, weight: .bold))
          Text(verbatim: "0/3").font(.subheadline).foregroundStyle(Color.MeetPR.goldText)
        }
        .padding(.bottom, 10)
        ForEach(1...3, id: \.self) { set in
          HStack(spacing: 13) {
            Text(String(set)).font(.footnote).frame(width: 29, height: 29)
              .overlay { Circle().strokeBorder(Color.MeetPR.textMuted, lineWidth: 1.6) }
            Text(verbatim: "140 kg × 5").font(.MeetPR.body(size: 18, weight: .semibold))
            Spacer()
          }
          .padding(.horizontal, 13).frame(height: 54).background(Color.MeetPR.surfaceCard)
          .overlay(alignment: .bottom) { Divider() }
        }
      }
      .padding(.leading, 18)
      .overlay(alignment: .leading) { Color.MeetPR.gold200.frame(width: 4) }
    }
    .padding(.horizontal, 20).padding(.top, 18)
  }
}

private struct UpdateCalendar: View {
  let progress: Double
  private var picked: Bool { progress >= 0.45 }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 9) {
        Text(verbatim: "W2D3").bold()
        HStack(spacing: 4) {
          Text(picked ? "12/18" : StudentStrings.localized(.updateFromDate))
            .foregroundStyle(Color.MeetPR.textMuted)
          if picked {
            Text(StudentStrings.localized(.updateToDate)).bold().foregroundStyle(
              Color.MeetPR.goldText)
          }
        }
        Spacer(minLength: 0)
        Label(StudentStrings.localized(.updateReset), systemImage: "arrow.uturn.backward")
          .font(.MeetPR.body(size: 16, weight: .semibold))
          .foregroundStyle(Color.MeetPR.goldText).padding(.horizontal, 13)
          .frame(height: 40).background(Color.MeetPR.goldSoft, in: .capsule)
          .opacity(picked ? 1 : 0)
      }
      .padding(.leading, 14).padding(.trailing, 4).frame(height: 46)
      HStack(spacing: 0) {
        ForEach(updateWords(.updateWeek), id: \.self) { day in
          Text(day).frame(maxWidth: .infinity)
        }
      }
      .font(.footnote).foregroundStyle(Color.MeetPR.textMuted).frame(height: 24)
      UpdateDateGrid(progress: progress)
      HStack {
        Text(StudentStrings.localized(.updateShift)).bold()
        Spacer()
        Capsule().fill(Color.MeetPR.borderStrong).frame(width: 50, height: 30)
          .overlay(alignment: .leading) { Circle().fill(.white).padding(2) }
      }
      .padding(.horizontal, 8).frame(height: 52)
      .overlay(alignment: .top) { Divider() }.padding(.top, 4).padding(.horizontal, 6)
      HStack(spacing: 10) {
        Text(StudentStrings.localized(.updateCancel))
          .frame(maxWidth: .infinity, minHeight: 54)
          .overlay { Capsule().strokeBorder(Color.MeetPR.borderStrong, lineWidth: 1.5) }
        Text(StudentStrings.localized(.updateConfirm))
          .foregroundStyle(picked ? Color.white : Color.MeetPR.textDisabled)
          .frame(maxWidth: .infinity, minHeight: 54)
          .background(picked ? Color.MeetPR.gold500 : Color.MeetPR.borderDefault, in: .capsule)
          .updateTap(progress, 0.68, 0.77, 0.86)
      }
      .bold().padding(.horizontal, 6).padding(.top, 6)
    }
    .font(.MeetPR.body(size: 17))
    .padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 14)
    .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 26))
    .compositingGroup()
    .shadow(color: Color.MeetPR.surfaceFocus.opacity(0.2), radius: 17, y: 16)
  }
}

private struct UpdateDateGrid: View {
  let progress: Double

  var body: some View {
    let travel = updateEase(progress, 0.46, 0.55)
    Grid(horizontalSpacing: 0, verticalSpacing: 0) {
      ForEach(0..<3, id: \.self) { row in
        GridRow {
          ForEach(0..<7, id: \.self) { column in
            let day = 14 + row * 7 + column
            UpdateDateCircle(day: day, ghost: day == 18 && progress >= 0.45)
              .frame(width: 361 / 7, height: 56)
          }
        }
      }
    }
    .overlay(alignment: .topLeading) {
      UpdateDateCircle(day: travel > 0.98 ? 20 : 18, selected: true, moving: travel > 0.02)
        .shadow(color: Color.MeetPR.gold900.opacity(0.3), radius: 5, y: 5)
        .offset(x: (4.5 + 2 * travel) * 361 / 7 - 22, y: 6)
    }
    .overlay(alignment: .topTrailing) {
      Color.clear.frame(width: 361 / 7, height: 56).updateTap(progress, 0.34, 0.43, 0.5)
    }
  }
}

private struct UpdateDateCircle: View {
  let day: Int
  var strip = false
  var selected = false
  var ghost = false
  var moving = false
  var pending = false

  var body: some View {
    let filled = selected || [14, 16, 21, 23, 25, 28, 30, 32].contains(day)
    VStack(spacing: 0) {
      if day == 32 {
        Text(verbatim: StudentStrings.localized(.updateJanuary))
          .font(.MeetPR.body(size: 10, weight: .semibold))
      }
      Text(String(day > 31 ? day - 31 : day))
        .font(.MeetPR.body(size: strip ? 16 : 18, weight: filled ? .semibold : .medium))
      if day == 18 && !strip && !moving {
        Text(StudentStrings.localized(.updateToday)).font(.MeetPR.body(size: 10, weight: .semibold))
          .foregroundStyle(filled ? Color.MeetPR.gold900 : Color.MeetPR.goldText)
      }
    }
    .foregroundStyle(filled ? Color.MeetPR.gold900 : Color.MeetPR.textPrimary)
    .frame(width: strip ? 40 : 44, height: strip ? 40 : 44)
    .background(
      pending ? Color.MeetPR.surfaceCard : (filled ? Color.MeetPR.gold200 : .clear), in: .circle
    )
    .overlay {
      if selected || ghost {
        Circle().strokeBorder(
          selected ? Color.MeetPR.gold500 : Color.MeetPR.borderStrong,
          lineWidth: selected ? 2.5 : 1.5)
      }
    }
    .overlay(alignment: .bottomTrailing) {
      if pending {
        Image(systemName: "clock").font(.caption2.bold())
          .foregroundStyle(Color.MeetPR.inkOnCTAFill).frame(width: 17, height: 17)
          .background(Color.MeetPR.gold500, in: .circle)
      } else if day == 14 || day == 16 {
        Image(systemName: "checkmark").font(.MeetPR.system(size: 10, weight: .bold))
          .foregroundStyle(.white).frame(width: 16, height: 16)
          .background(Color.MeetPR.success, in: .circle)
          .overlay { Circle().stroke(Color.MeetPR.surfaceCard, lineWidth: 2) }
          .offset(x: 2, y: 1)
      }
    }
  }
}

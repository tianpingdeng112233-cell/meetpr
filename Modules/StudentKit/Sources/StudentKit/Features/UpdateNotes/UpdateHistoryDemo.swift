import DesignSystem
import SwiftUI

struct UpdateHistoryDemo: View {
  let progress: Double
  private var reset: Double { updateEase(progress, 0.94, 1) }
  private var zoom: Double { updateEase(progress, 0.16, 0.32) - reset }
  private var details: Double { updateEase(progress, 0.54, 0.7) - reset }

  var body: some View {
    let level = details > 0.5 ? 2 : zoom > 0.5 ? 1 : 0
    VStack(spacing: 0) {
      UpdateHistoryHeader(level: level)
      VStack(spacing: 0) {
        HStack(spacing: 0) {
          let days = updateWords(.updateShortWeek)
          ForEach(days.indices, id: \.self) { index in
            let day = days[index]
            Text(day).frame(maxWidth: .infinity)
          }
        }
        .font(.footnote.weight(.semibold)).frame(height: 34)
        .overlay(alignment: .bottom) { Divider() }
        ForEach(0..<3, id: \.self) { week in
          UpdateHistoryWeek(week: week, zoom: zoom, details: details)
        }
      }
      .frame(height: 364, alignment: .top)
      .background(Color.MeetPR.surfaceCard)
      .clipped()
    }
    .lineLimit(1)
    .minimumScaleFactor(0.65)
    .overlay { UpdatePinch(progress: progress) }
  }
}

private struct UpdateHistoryHeader: View {
  let level: Int

  var body: some View {
    HStack(spacing: 9) {
      Image(systemName: "chevron.left").font(.title3).padding(.trailing, 8)
      VStack(alignment: .leading, spacing: 0) {
        Text(StudentStrings.localized(.updateYear))
          .font(.footnote).foregroundStyle(Color.MeetPR.textMuted)
        HStack(spacing: 7) {
          Text(StudentStrings.localized(.updateMonth)).font(.MeetPR.body(size: 27, weight: .bold))
          Image(systemName: "chevron.down").font(.subheadline.bold())
        }
      }
      Spacer(minLength: 0)
      UpdatePill(
        text: updateWords(.updateLevels).dropFirst(level).first ?? "",
        symbol: level == 0 ? "rectangle" : "rectangle.split.1x2", dropdown: true)
      UpdatePill(
        text: StudentStrings.localized(.updateStats), symbol: "chart.bar.fill", selected: true)
    }
    .padding(.leading, 18).padding(.trailing, 14).padding(.top, 8).frame(height: 86)
  }
}

private struct UpdateHistoryWeek: View {
  let week: Int
  let zoom: Double
  let details: Double
  private static let sessions = [
    [0: [0, 1, 2], 3: [3, 4, 1], 4: [5, 6, 7], 6: [8, 9]],
    [1: [0, 1, 2], 2: [3, 4], 4: [5, 6, 7], 6: [8, 9]],
    [0: [0, 1, 2], 3: [3, 4], 4: [5, 6]],
  ]
  private static let loads = [
    "3×5 140", "3×10 190", "3×12 40", "5×5 95", "3×8 80",
    "3×4 165", "3×8 70", "3×12 —", "4×4 85", "3×10 55",
  ]
  private static let moves = updateWords(.updateMoves)

  var body: some View {
    let sessions = Self.sessions[week]
    HStack(alignment: .top, spacing: 0) {
      ForEach(0..<7, id: \.self) { column in
        VStack(spacing: 0) {
          Text(String(7 + week * 7 + column))
            .font(.MeetPR.body(size: 17, weight: .bold))
            .foregroundStyle(column > 4 ? Color.MeetPR.textMuted : Color.MeetPR.textPrimary)
            .frame(height: 25)
          if let moves = sessions[column] {
            let number = sessions.keys.filter { $0 <= column }.count
            Text(verbatim: "W\(week + 2)D\(number)")
              .font(.MeetPR.system(size: 12.5, weight: .bold))
              .foregroundStyle(Color.MeetPR.workoutLabelText)
              .frame(maxWidth: .infinity, minHeight: 21)
              .background(Color.MeetPR.workoutLabel, in: .rect(cornerRadius: 7))
              .padding(.top, 7)
            ForEach(moves, id: \.self) { move in
              VStack(alignment: .leading, spacing: 0) {
                Text(Self.moves.dropFirst(move).first ?? "")
                  .lineLimit(2).fixedSize(horizontal: false, vertical: true).frame(minHeight: 14)
                Text(Self.loads[move]).bold().frame(height: 14 * details).clipped().opacity(details)
              }
              .font(.MeetPR.system(size: 11, weight: .medium))
              .padding(.vertical, 3).padding(.horizontal, 4)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(Color.MeetPR.workoutMove, in: .rect(cornerRadius: 5))
              .offset(y: -8 * (1 - zoom)).opacity(zoom).padding(.top, 4)
            }
          }
        }
        .padding(.horizontal, 2).frame(width: 393 / 7).fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(.top, 11)
    .frame(height: 82 + zoom * (week == 1 ? 86 : 80) + details * 46, alignment: .top)
    .clipped().overlay(alignment: .bottom) { Divider() }
  }
}

private struct UpdatePinch: View {
  let progress: Double

  var body: some View {
    let first = progress < 0.44
    let spread = first ? updateEase(progress, 0.12, 0.32) : updateEase(progress, 0.5, 0.7)
    let opacity =
      first
      ? updateEase(progress, 0.05, 0.1) - updateEase(progress, 0.33, 0.39)
      : updateEase(progress, 0.45, 0.49) - updateEase(progress, 0.71, 0.77)
    ForEach([-1.0, 1.0], id: \.self) { direction in
      UpdateTouch().opacity(opacity)
        .position(x: 196 + direction * (18 + 48 * spread), y: 250 - direction * (16 + 52 * spread))
    }
  }
}

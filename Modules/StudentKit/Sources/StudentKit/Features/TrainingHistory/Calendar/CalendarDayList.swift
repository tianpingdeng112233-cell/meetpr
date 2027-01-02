import ChatUI
import DesignSystem
import SwiftUI

struct CalendarDayList: View {
  let data: StudentCalendarData
  @Binding var selection: Date
  let open: (HistoryTarget) -> Void

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        Text(selection, format: .dateTime.month(.abbreviated).day().weekday(.abbreviated))
          .font(.subheadline.bold()).foregroundStyle(CalendarStyle.secondary)
          .padding(.bottom, 6)
        ForEach(data.sessions[selection] ?? []) { session in
          Button {
            open(session.destination)
          } label: {
            HStack {
              VStack(alignment: .leading, spacing: 4) {
                Text(session.code).font(.MeetPR.body(size: 18, weight: .bold))
                CalendarStatus(session: session, summary: true)
              }
              Spacer()
              Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }.frame(minHeight: 52).contentShape(.rect)
          }
          ForEach(session.moves) { move in
            Divider()
            HStack(spacing: 8) {
              Text(move.name).font(.MeetPR.body(size: 15, weight: .semibold))
              if move.isAdded { tag(.addedAdded) }
              if !move.sets.isEmpty && move.sets.allSatisfy(\.imported) { tag(.calendarImported) }
            }.padding(.top, 12).padding(.bottom, 6)
            WrappingChipLayout {
              ForEach(move.sets) { row in
                CalendarSetChip(name: move.name, row: row)
              }
            }.padding(.bottom, 10)
          }
          Color.clear.frame(height: 18)
        }
        ForEach(data.moved[selection] ?? []) { session in
          Divider()
          Button {
            selection = session.date
          } label: {
            HStack(spacing: 9) {
              Image(systemName: "arrow.turn.down.right")
              Text(session.movedText(calendar: data.calendar))
              Spacer()
              Image(systemName: "chevron.right")
            }.font(.subheadline).frame(minHeight: 52).contentShape(.rect)
          }
        }
        if data.grid.days[selection] == nil {
          Label(StudentStrings.localized(.calendarRest), systemImage: "calendar")
            .foregroundStyle(CalendarStyle.secondary).frame(maxWidth: .infinity, minHeight: 90)
        }
      }.padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 60)
    }
  }

  private func tag(_ key: StudentStrings.Key) -> some View {
    Text(StudentStrings.localized(key)).font(.caption)
      .padding(.horizontal, 7).padding(.vertical, 2)
      .foregroundStyle(Color.MeetPR.goldText)
      .background(Color.MeetPR.workoutAction, in: .capsule)
  }
}

struct CalendarStatus: View {
  let session: CalendarSession
  let summary: Bool
  var body: some View {
    HStack(spacing: 6) {
      if session.state == .pending {
        Circle().strokeBorder(Color.MeetPR.textMuted, lineWidth: 1.5).frame(width: 9, height: 9)
      } else {
        Circle().fill(session.state == .done ? CalendarStyle.success : CalendarStyle.active)
          .frame(width: 9, height: 9)
      }
      Text(summary ? session.listSummary : session.status)
    }.font(.footnote).foregroundStyle(CalendarStyle.secondary)
  }
}

struct CalendarSetChip: View {
  let name: String
  let row: CalendarSet
  @Environment(CompletedVideoReplayModel.self) private var replay: CompletedVideoReplayModel?
  @Environment(VideoAttachmentViewModel.self) private var uploads: VideoAttachmentViewModel?

  var body: some View {
    let pending = row.logID == nil
    let missed = row.missed && !row.assumed
    HStack(spacing: 4) {
      Text(row.historyLoad).bold()
      Text("× \(row.repetitionText)")
        .accessibilityLabel(
          Text(
            "× \(row.repetitionText)"
              + (missed ? " · " + StudentStrings.localized(.calendarMissed) : ""))
        )
      if row.actualRIR != nil && !row.historyLoad.contains("RIR")
        || row.actualRIR == nil && row.rpe != nil && !row.historyLoad.contains("RPE")
      {
        Text(row.actualRIR == nil ? "RPE \(row.effortText)" : row.effortText)
          .font(.MeetPR.body(size: 11, weight: .semibold))
          .foregroundStyle(
            missed || pending || row.assumed
              ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.MeetPR.goldText))
      }
      if row.assumed && !row.imported { Text(StudentStrings.localized(.calendarAssumed)) }
      if let video = replay?.historyVideo(setLogID: row.logID) {
        Button {
          replay?.open(
            video,
            badge: VideoBadgeInfo(
              exerciseName: name,
              weightKg: row.weight.map { NSDecimalNumber(decimal: $0).doubleValue },
              reps: row.reps, setType: row.setType,
              rpe: row.rpe.map { NSDecimalNumber(decimal: $0).doubleValue },
              setOrdinal: row.index + 1))
        } label: {
          Image(systemName: "video.fill").font(.body).foregroundStyle(CalendarStyle.success)
            .frame(width: 44, height: 44).contentShape(.rect)
        }.accessibilityLabel(StudentStrings.localized(.calendarPlay)).padding(-5)
      } else if replay?.allowsRetry == true, let failure = replay?.uploadState(setLogID: row.logID)
      {
        Button {
          Task { await uploads?.retry(setLogID: failure.setLogID) }
        } label: {
          Image(systemName: "exclamationmark.triangle.fill").font(.body)
            .foregroundStyle(Color.MeetPR.failure).frame(width: 44, height: 44).contentShape(.rect)
        }.accessibilityLabel(StudentStrings.localized(.videoNotDelivered)).padding(-5)
      }
    }
    .font(.MeetPR.body(size: 13)).monospacedDigit()
    .foregroundStyle(
      missed
        ? Color.MeetPR.failure
        : (pending || row.assumed ? Color.MeetPR.textMuted : CalendarStyle.ink)
    )
    .padding(.horizontal, 10).frame(minHeight: 34)
    .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 9))
    .overlay {
      RoundedRectangle(cornerRadius: 9).strokeBorder(
        Color.MeetPR.borderSubtle,
        style: StrokeStyle(lineWidth: 1, dash: pending ? [3] : []))
    }
    .accessibilityElement(children: .contain)
  }
}

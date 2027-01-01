import ChatUI
import CoreModels
import DesignSystem
import SwiftUI

struct CalendarExercisePanel: View {
  let move: CalendarMove
  let expanded: Bool
  let toggle: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      Button(action: toggle) {
        HStack(spacing: 0) {
          Text(move.name + (move.isAdded ? " · " + StudentStrings.localized(.addedAdded) : ""))
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
          CalendarBlocks(
            move: move, setsWidth: CalendarSpace.point56,
            weightWidth: CalendarSpace.point40
          )
          .padding(.trailing, CalendarSpace.space2)
          Group {
            if move.done {
              CalendarMark(state: .done)
            } else if move.completedCount > 0 {
              Text(verbatim: "\(move.completedCount)/\(move.sets.count)").foregroundStyle(
                Color.MeetPR.goldText)
            } else {
              Text(verbatim: "—").foregroundStyle(.tertiary)
            }
          }
          .frame(width: CalendarSpace.point64)
          Image(systemName: expanded ? "chevron.up" : "chevron.down")
            .font(.caption2.bold()).frame(width: CalendarSpace.space3)
        }
        .font(.subheadline.weight(.semibold))
        .minimumScaleFactor(0.7)
        .padding(.horizontal, CalendarSpace.space4)
        .padding(.vertical, CalendarSpace.space2)
        .frame(minHeight: CalendarSpace.point48)
        .background(
          expanded ? CalendarStyle.selected : CalendarStyle.pill,
          in: .rect(cornerRadius: CalendarSpace.space6)
        )
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("calendar.details.\(move.id)")
      if expanded {
        VStack(spacing: 0) {
          if let note = move.note {
            Text(note).font(.footnote).foregroundStyle(.secondary)
              .frame(maxWidth: .infinity, alignment: .leading).padding(.top, CalendarSpace.space2)
          }
          CalendarSetLine(name: move.name, row: nil)
          ForEach(move.sets) { row in
            Divider()
            CalendarSetLine(name: move.name, row: row)
            if let note = CoachNoteDisplay.historyNote(row.plan) {
              Text(note).font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(
                  .bottom, CalendarSpace.space2)
            }
          }
        }
        .padding(.horizontal, CalendarSpace.space3)
        .padding(.bottom, CalendarSpace.space1)
      }
    }
    .background(
      expanded ? CalendarStyle.secondary.opacity(0.045) : .clear,
      in: .rect(cornerRadius: CalendarSpace.space6))
  }
}

private struct CalendarSetLine: View {
  let name: String
  let row: CalendarSet?
  @Environment(CompletedVideoReplayModel.self) private var replay: CompletedVideoReplayModel?
  @Environment(VideoAttachmentViewModel.self) private var uploads: VideoAttachmentViewModel?

  var body: some View {
    HStack(spacing: 0) {
      if let row {
        HStack(spacing: CalendarSpace.space1) {
          Text(verbatim: String(row.index + 1))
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
              Image(systemName: "video.fill")
                .foregroundStyle(CalendarStyle.success)
                .frame(
                  width: CalendarSpace.minimumHitTarget, height: CalendarSpace.minimumHitTarget
                )
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(StudentStrings.localized(.calendarPlay))
            .accessibilityIdentifier("calendar.video.\(row.index + 1)")
          } else if let failure = replay?.uploadState(setLogID: row.logID) {
            Button {
              Task { await uploads?.retry(setLogID: failure.setLogID) }
            } label: {
              Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.MeetPR.failure)
                .frame(
                  width: CalendarSpace.minimumHitTarget, height: CalendarSpace.minimumHitTarget)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(StudentStrings.localized(.videoNotDelivered))
          }
        }
        .frame(width: CalendarSpace.point64, alignment: .leading)
        Text(row.loadText).bold().frame(maxWidth: .infinity)
        Text(row.repetitionText).frame(maxWidth: .infinity)
        Text(row.effortText).frame(maxWidth: .infinity)
        CalendarSetStatus(row: row).frame(maxWidth: .infinity)
      } else {
        Text(StudentStrings.localized(.calendarSet)).frame(
          width: CalendarSpace.point64, alignment: .leading)
        Text(StudentStrings.localized(.calendarLoad) + " kg").frame(maxWidth: .infinity)
        Text(StudentStrings.localized(.calendarReps)).frame(maxWidth: .infinity)
        Text(verbatim: "RPE").frame(maxWidth: .infinity)
        Text(StudentStrings.localized(.calendarState)).frame(maxWidth: .infinity)
      }
    }
    .font(row == nil ? .caption : .subheadline)
    .monospacedDigit()
    .foregroundStyle(row == nil ? CalendarStyle.secondary : CalendarStyle.ink)
    .frame(minHeight: row == nil ? CalendarSpace.point30 : CalendarSpace.point36)
    .lineLimit(1)
    .minimumScaleFactor(0.55)
    .padding(.leading, CalendarSpace.space1)
  }

}

private struct CalendarSetStatus: View {
  let row: CalendarSet
  var body: some View {
    if row.assumed {
      Text(StudentStrings.localized(row.imported ? .calendarImported : .calendarAssumed))
        .foregroundStyle(.secondary)
    } else if row.missed {
      Text(StudentStrings.localized(.calendarMissed)).foregroundStyle(Color.MeetPR.failure)
    } else if row.completed {
      Image(systemName: "checkmark").bold()
        .foregroundStyle(CalendarStyle.success)
        .accessibilityLabel(StudentStrings.localized(.calendarDone))
    } else {
      Text(StudentStrings.localized(.calendarPending)).foregroundStyle(.secondary)
    }
  }
}

private struct CalendarBlocks: View {
  let move: CalendarMove
  let setsWidth: CGFloat
  let weightWidth: CGFloat

  var body: some View {
    VStack(spacing: 0) {
      ForEach(move.blocks.indices, id: \.self) { idx in
        let block = move.blocks[idx]
        HStack(spacing: 0) {
          Text(block.setsText).foregroundStyle(CalendarStyle.secondary).frame(width: setsWidth)
          Text(block.weight)
            .frame(width: weightWidth, alignment: .trailing)
        }
      }
    }
    .lineLimit(1)
    .minimumScaleFactor(0.5)
    .monospacedDigit()
  }
}

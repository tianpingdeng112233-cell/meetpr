import CoreModels
import DesignSystem
import SwiftUI

struct CalendarSessionDetail: View {
  let data: StudentCalendarData
  let session: CalendarSession
  @State private var expanded: UUID?
  @Environment(CompletedVideoReplayModel.self) private var replay: CompletedVideoReplayModel?
  @Environment(VideoAttachmentViewModel.self) private var uploads: VideoAttachmentViewModel?

  init(data: StudentCalendarData, session: CalendarSession, move: UUID?) {
    self.data = data
    self.session = session
    _expanded = State(initialValue: move)
  }

  var body: some View {
    VStack(spacing: 0) {
      CalendarSubpageBar(title: .calendarDetail)
      ScrollView {
        VStack(spacing: 0) {
          CalendarSessionSummary(session: session)
          if let day = session.day, replay?.allowsRetry == true {
            let failed = (replay?.local ?? []).filter {
              $0.trainingDate == day.scheduledDate && VideoDeliveryPresentation.hasFailure($0)
            }
            if !failed.isEmpty {
              VideoFailureBanner(count: failed.count, historical: true) {
                Task {
                  for record in failed {
                    await uploads?.retry(setLogID: record.setLogID) { attachment in
                      pendingID(attachment, day: day)
                    }
                  }
                }
              }
            }
          }
          CalendarMoveHeader()
          VStack(spacing: CalendarSpace.space2) {
            ForEach(session.moves) { move in
              CalendarExercisePanel(move: move, expanded: expanded == move.id) {
                withAnimation(.easeInOut(duration: 0.19)) {
                  expanded = expanded == move.id ? nil : move.id
                }
              }
            }
          }
        }
        .padding(.horizontal, CalendarSpace.point14)
        .padding(.bottom, CalendarSpace.space4)
      }
      .scrollIndicators(.hidden)
    }
    .foregroundStyle(CalendarStyle.ink)
    .background(CalendarStyle.paper)
    #if os(iOS)
      .toolbar(.hidden, for: .navigationBar, .tabBar)
    #endif
  }

  private func pendingID(_ record: VideoAttachment, day: StudentPlanDay) -> UUID? {
    let drafts = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: data.logs)
    if let draft = drafts.first(where: {
      record.awaitsSet(draftID: $0.id, trainingDate: day.scheduledDate, slot: $0.pendingVideoSlot)
    }) {
      return draft.loggedSetID
    }
    return data.added.first { $0.planDayID == day.id && $0.id == record.pendingDraftID }?.id
  }
}

private struct CalendarSessionSummary: View {
  let session: CalendarSession
  var body: some View {
    let sets = session.sets
    let planned = session.state == .pending
    let volume = planned ? sets.filter { !$0.warmup }.reduce(0) { $0 + $1.volume } : session.volume
    VStack(alignment: .leading, spacing: CalendarSpace.point6) {
      HStack(alignment: .center, spacing: CalendarSpace.space2) {
        Text(session.date, format: .dateTime.month(.abbreviated).day()).font(.title.bold())
        Text(session.date, format: .dateTime.weekday(.abbreviated)).font(.headline)
        Spacer(minLength: 0)
        CalendarMark(state: session.state, label: true).font(.subheadline.weight(.medium))
      }
      HStack(spacing: CalendarSpace.point6) {
        if let week = session.week, let number = session.number {
          Text(StudentStrings.replacing(.calendarWeekFormat, values: [String(week)]))
          Text(verbatim: "·")
          Text(StudentStrings.replacing(.calendarDayFormat, values: [String(number)]))
          Text(verbatim: "·")
        }
        Text("\(session.moves.count) " + StudentStrings.localized(.calendarExercises))
      }
      .font(.footnote)
      .foregroundStyle(CalendarStyle.secondary)
      HStack(spacing: CalendarSpace.space2) {
        CalendarMetric(
          label: planned ? .calendarPlannedSets : .calendarProgress,
          value: String(planned ? sets.count : sets.filter(\.recorded).count),
          unit: planned ? "" : "/ \(sets.count)")
        Spacer(minLength: 0)
        CalendarMetric(
          label: planned ? .calendarPlannedVolume : .calendarVolume,
          value: volume.formatted(.number.grouping(.never).precision(.fractionLength(0...2))),
          unit: "kg")
        Spacer(minLength: 0)
        if planned {
          CalendarMetric(
            label: .calendarPlannedReps,
            value: !sets.isEmpty && sets.allSatisfy { $0.setType.isFailure && $0.reps == nil }
              ? StudentStrings.localized(.loadTypeFailure)
              : String(sets.compactMap(\.reps).reduce(0, +)), unit: "")
        } else {
          CalendarMetric(
            label: session.state == .active ? .calendarElapsed : .calendarDuration,
            value: session.minutes.map { "≈\(max(1, Int($0.rounded())))" } ?? "—",
            unit: StudentStrings.localized(.calendarMinutes))
        }
      }
      .padding(.top, CalendarSpace.space3)
      .padding(.bottom, CalendarSpace.space3)
      Divider()
    }
    .padding(.horizontal, CalendarSpace.space1)
    .padding(.top, CalendarSpace.space4)
    .lineLimit(1)
    .minimumScaleFactor(0.64)
  }
}

struct CalendarMetric: View {
  let label: StudentStrings.Key
  var symbol: String?
  let value: String
  let unit: String

  var body: some View {
    VStack(alignment: .leading, spacing: CalendarSpace.point6) {
      HStack(spacing: CalendarSpace.space1) {
        if let symbol { Image(systemName: symbol) }
        Text(StudentStrings.localized(label))
      }
      .font(.caption.weight(.medium))
      .foregroundStyle(CalendarStyle.secondary)
      HStack(alignment: .firstTextBaseline, spacing: CalendarSpace.point2) {
        Text(value).font(.title3.bold()).monospacedDigit()
        Text(unit).font(.caption.weight(.medium)).foregroundStyle(CalendarStyle.secondary)
      }
    }
    .lineLimit(1)
    .minimumScaleFactor(0.62)
  }
}

private struct CalendarMoveHeader: View {
  var body: some View {
    HStack(spacing: 0) {
      Text(StudentStrings.localized(.calendarAction)).frame(
        maxWidth: .infinity, alignment: .leading)
      Text(StudentStrings.localized(.calendarSets)).frame(width: CalendarSpace.point56)
      Text(StudentStrings.localized(.calendarLoad) + " kg").frame(width: CalendarSpace.point48)
      Text(StudentStrings.localized(.calendarComplete)).frame(width: CalendarSpace.point64)
      Color.clear.frame(width: CalendarSpace.space3, height: 1)
    }
    .padding(.horizontal, CalendarSpace.space4)
    .padding(.top, CalendarSpace.space3)
    .padding(.bottom, CalendarSpace.space2)
    .font(.caption)
    .lineLimit(1)
    .minimumScaleFactor(0.65)
    .foregroundStyle(CalendarStyle.secondary)
  }
}

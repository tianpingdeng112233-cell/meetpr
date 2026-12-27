import CoreModels
import DesignSystem
import SwiftUI

struct CalendarStatsScreen: View {
  let data: StudentCalendarData
  let model: TrainingHistoryViewModel
  let studentID: UUID
  @State private var date: Date
  @State private var yearly: Bool
  @State private var points: [E1RMHistoryPoint] = []
  @State private var failure = false
  @Environment(CompletedVideoReplayModel.self) private var replay: CompletedVideoReplayModel?

  init(
    data: StudentCalendarData, date: Date, yearly: Bool, model: TrainingHistoryViewModel,
    studentID: UUID
  ) {
    self.data = data
    self.model = model
    self.studentID = studentID
    _date = State(initialValue: date)
    _yearly = State(initialValue: yearly)
  }

  var body: some View {
    let report = data.report(
      for: date, yearly: yearly, videos: replay?.videos ?? [],
      local: replay?.local ?? [], points: points, videosLoaded: replay?.videosLoaded == true)
    VStack(spacing: 0) {
      CalendarSubpageBar(title: .calendarTitle)
      HStack {
        CalendarPeriodButton(date: date, yearly: yearly) { date = $0 }
        Spacer()
        CalendarSegments(yearly: yearly) { yearly = $0 }
      }
      .padding(.horizontal, CalendarSpace.space4)
      .padding(.vertical, CalendarSpace.point10)
      ScrollView {
        VStack(alignment: .leading, spacing: CalendarSpace.point14) {
          if failure {
            Button(
              StudentStrings.localized(.calendarNoStats) + " · "
                + StudentStrings.localized(.trainingHistoryView023)
            ) {
              Task { await load() }
            }
            .font(.footnote)
          }
          HStack(spacing: CalendarSpace.space2) {
            CalendarMetric(
              label: .calendarVolume, symbol: "dumbbell",
              value: report.volume.formatted(
                .number.grouping(.never).precision(.fractionLength(0...2))), unit: "kg"
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            CalendarMetric(
              label: .calendarAverage, symbol: "clock",
              value: report.averageMinutes.map(String.init) ?? "—",
              unit: StudentStrings.localized(.calendarMinutes)
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            CalendarMetric(
              label: .calendarVideos, symbol: "video",
              value: report.videoText, unit: StudentStrings.localized(.calendarCount)
            )
            .frame(maxWidth: .infinity, alignment: .leading)
          }
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, CalendarSpace.space3)
          .padding(.vertical, CalendarSpace.space4)
          .background(CalendarStyle.paper, in: .rect(cornerRadius: CalendarSpace.space4))
          CalendarLiftTable(report: report)
          CalendarBucketTable(
            buckets: report.buckets.filter {
              $0.id <= data.today || $0.volume != 0 || $0.videos > 0
            },
            yearly: yearly)
          if report.videoIncomplete {
            Text(StudentStrings.localized(.calendarVideoNote))
              .font(.caption)
              .foregroundStyle(CalendarStyle.secondary)
              .padding(.horizontal, CalendarSpace.space1)
          }
          Text(StudentStrings.localized(.calendarTimeNote))
            .font(.caption)
            .foregroundStyle(CalendarStyle.secondary)
            .padding(.horizontal, CalendarSpace.space1)
        }
        .padding(.horizontal, CalendarSpace.point14)
        .padding(.bottom, CalendarSpace.space4)
      }
      .refreshable {
        await replay?.load(studentID: studentID)
        await load()
      }
    }
    .background(Color.MeetPR.bgBase)
    .foregroundStyle(CalendarStyle.ink)
    .task { await load() }
    #if os(iOS)
      .toolbar(.hidden, for: .navigationBar, .tabBar)
    #endif
  }

  private func load() async {
    do {
      points = try await model.estimates(studentID: studentID)
      failure = false
    } catch {
      if !error.isTaskCancellation { failure = true }
    }
  }
}

private struct CalendarLiftTable: View {
  let report: CalendarReport
  private let titles: [StudentStrings.Key] = [.calendarSquat, .calendarBench, .calendarDeadlift]

  var body: some View {
    VStack(alignment: .leading, spacing: CalendarSpace.space3) {
      HStack {
        Text(StudentStrings.localized(.calendarGrowth)).font(.headline)
        Spacer()
        HStack(alignment: .firstTextBaseline, spacing: CalendarSpace.point2) {
          Text(formattedChange(report.total.delta)).font(.title2.bold())
          Text(verbatim: "kg").font(.caption.bold())
        }
        .foregroundStyle(
          report.total.delta == nil ? CalendarStyle.secondary : Color.MeetPR.goldText)
      }
      Grid(horizontalSpacing: CalendarSpace.space2, verticalSpacing: CalendarSpace.point10) {
        CalendarReportHeader(
          labels: [.calendarLift, .calendarFirst, .calendarLast, .calendarDelta],
          kilogramIndex: 3)
        ForEach(report.lifts.indices, id: \.self) { index in
          Divider()
          CalendarLiftLine(label: titles[index], change: report.lifts[index])
        }
        Divider()
        CalendarLiftLine(label: .calendarSum, change: report.total).bold()
      }
      .font(.subheadline)
      .monospacedDigit()
      .lineLimit(1)
      .minimumScaleFactor(0.6)
      Text(StudentStrings.localized(.calendarCriteria)).font(.caption).foregroundStyle(
        CalendarStyle.secondary)
    }
    .padding(CalendarSpace.space4)
    .background(CalendarStyle.paper, in: .rect(cornerRadius: CalendarSpace.space4))
  }
}

private func formattedChange(_ value: Double?) -> String {
  value?.formatted(
    .number.grouping(.never).sign(strategy: .always(includingZero: false)).precision(
      .fractionLength(0...1))) ?? "—"
}

private struct CalendarLiftLine: View {
  let label: StudentStrings.Key
  let change: CalendarLoadChange

  var body: some View {
    GridRow {
      Text(StudentStrings.localized(label)).frame(maxWidth: .infinity, alignment: .leading)
      Text(
        change.first?.formatted(.number.grouping(.never).precision(.fractionLength(0...1))) ?? "—"
      )
      .frame(maxWidth: .infinity, alignment: .trailing)
      Text(
        change.last?.formatted(.number.grouping(.never).precision(.fractionLength(0...1))) ?? "—"
      )
      .frame(maxWidth: .infinity, alignment: .trailing)
      Text(formattedChange(change.delta))
        .foregroundStyle(change.delta == nil ? CalendarStyle.secondary : Color.MeetPR.goldText)
        .bold().frame(maxWidth: .infinity, alignment: .trailing)
    }
  }
}

private struct CalendarReportHeader: View {
  let labels: [StudentStrings.Key]
  let kilogramIndex: Int

  var body: some View {
    GridRow {
      ForEach(labels.indices, id: \.self) { idx in
        Text(StudentStrings.localized(labels[idx]) + (idx == kilogramIndex ? " kg" : ""))
          .font(.caption)
          .foregroundStyle(CalendarStyle.secondary)
          .frame(maxWidth: .infinity, alignment: idx == 0 ? .leading : .trailing)
      }
    }
  }
}

private struct CalendarBucketTable: View {
  let buckets: [CalendarReport.Bucket]
  let yearly: Bool
  var body: some View {
    if !buckets.isEmpty {
      VStack(alignment: .leading, spacing: CalendarSpace.space3) {
        Text(StudentStrings.localized(yearly ? .calendarMonthSplit : .calendarWeekSplit)).font(
          .headline)
        Grid(horizontalSpacing: CalendarSpace.space2, verticalSpacing: CalendarSpace.point10) {
          CalendarReportHeader(
            labels: [.calendarDate, .calendarShortVolume, .calendarAverage, .calendarShortVideos],
            kilogramIndex: 1)
          ForEach(buckets) { bucket in
            Divider()
            GridRow {
              Group {
                if yearly {
                  Text(bucket.id, format: .dateTime.month(.abbreviated))
                } else {
                  Text(
                    verbatim: String(Calendar.current.component(.day, from: bucket.id)) + "–"
                      + bucket.end.formatted(.dateTime.day()))
                }
              }
              .frame(maxWidth: .infinity, alignment: .leading)
              Text(
                bucket.volume, format: .number.grouping(.never).precision(.fractionLength(0...2))
              )
              .frame(maxWidth: .infinity, alignment: .trailing)
              Text(
                bucket.averageMinutes.map {
                  String($0) + " " + StudentStrings.localized(.calendarMinutes)
                } ?? "—"
              )
              .frame(maxWidth: .infinity, alignment: .trailing)
              Text("\(bucket.videoText) " + StudentStrings.localized(.calendarCount))
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
          }
        }
        .font(.subheadline)
        .lineLimit(1)
        .minimumScaleFactor(0.58)
        .monospacedDigit()
      }
      .padding(CalendarSpace.space4)
      .background(CalendarStyle.paper, in: .rect(cornerRadius: CalendarSpace.space4))
    }
  }
}

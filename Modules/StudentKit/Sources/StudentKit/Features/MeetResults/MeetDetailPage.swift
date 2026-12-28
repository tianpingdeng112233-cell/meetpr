import CoreModels
import DesignSystem
import SwiftUI

struct MeetTotalNumber: View {
  let value: String?
  var event = MeetEvent.threeLift
  var spellsMissing = false
  var hero = false
  @ScaledMetric(relativeTo: .largeTitle) private var heroSize = 68.0
  init(
    value: String?, event: MeetEvent = .threeLift, spellsMissing: Bool = false, hero: Bool = false
  ) {
    self.value = value
    self.event = event
    self.spellsMissing = spellsMissing
    self.hero = hero
  }

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 4) {
      Text(
        MeetStyle.kg(
          value, missing: spellsMissing ? meetText(event == .threeLift ? .noTotal : .noLift) : "—")
      )
      .font(
        hero
          ? .system(size: heroSize, weight: .heavy, design: .rounded)
          : .system(.largeTitle, design: .rounded, weight: .heavy)
      ).monospacedDigit().lineLimit(1).minimumScaleFactor(0.45)
      if value != nil { Text("kg").font(.headline) }
    }.foregroundStyle(Color.MeetPR.goldText)
  }
}

struct MeetLiftLine: View {
  let summary: MeetResultSummary
  var body: some View {
    Text(
      LiftFamily.allCases.map {
        $0.studentDisplayName + " " + MeetStyle.kg(summary.best($0), missing: "×")
      }
      .joined(separator: " · ")
    ).font(.subheadline.monospacedDigit())
  }
}

extension MeetRecords {
  var message: String? {
    if total && lifts.count == 3 { return meetText(.recordAll) }
    let liftNames = StudentStrings.listSeparated(lifts.map(\.studentDisplayName))
    let items = [
      total ? meetText(.recordTotal) : nil, lifts.isEmpty ? nil : meetText(.recordLifts, liftNames),
    ].compactMap { $0 }
    return items.isEmpty ? nil : items.joined(separator: " · ")
  }
}

extension MeetResultDetail {
  var recordMessage: String? {
    switch summary.meetEvent {
    case .threeLift: records.message
    case .bench: isRecord ? meetText(.recordBench) : nil
    case .deadlift: isRecord ? meetText(.recordDeadlift) : nil
    }
  }
}

struct MeetDetailPage: View {
  let detail: MeetResultDetail
  let edit: () -> Void
  var body: some View {
    let result = detail.summary
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        HStack {
          Text(result.name).font(.headline)
          MeetEventBadge(event: result.meetEvent)
          Spacer()
          if let place = result.place { MeetPlaceBadge(place: place) }
        }
        Text(
          [
            String(result.meetDate.suffix(5)).replacing("-", with: "/"),
            result.federation + " " + result.weightClass + " kg",
            meetText(result.equipment == .raw ? .raw : .equipped),
            meetText(.weighIn) + " " + detail.bodyweightKg + " kg",
          ].joined(separator: " · ")
        )
        .font(.caption).foregroundStyle(.secondary)
        VStack(alignment: .leading, spacing: 6) {
          Text(result.meetEvent.resultTitle).font(.caption.bold())
          MeetTotalNumber(
            value: result.resultWeight, event: result.meetEvent, spellsMissing: true, hero: true)
          HStack {
            if let points = MeetStyle.gl(result.points) { Text(points) }
            Spacer()
            if let delta = MeetStyle.delta(detail.previousDelta) {
              Text(delta).foregroundStyle(
                (Double(detail.previousDelta ?? "") ?? 0) > 0
                  ? Color.MeetPR.success : .secondary)
            }
          }.font(.subheadline.monospacedDigit())
        }.padding().background(MeetStyle.warm, in: .rect(cornerRadius: 18))
        if let message = detail.recordMessage { MeetRecordStrip(message: message) }
        if result.entryMode == .attempts || result.meetEvent == .threeLift {
          VStack(alignment: .leading, spacing: 10) {
            if result.entryMode == .attempts {
              HStack {
                Text(result.meetEvent.attemptsTitle).bold()
                Spacer()
                Text(
                  meetText(
                    .successCount, String(detail.attempts.filter(\.successful).count),
                    String(detail.attempts.filter { $0.weightKg != nil }.count))
                ).font(.caption)
              }
              MeetAttemptsGrid(
                event: result.meetEvent, attempts: detail.attempts,
                lightsRecorded: detail.lightsRecorded)
            } else {
              ForEach(LiftFamily.allCases, id: \.self) { lift in
                LabeledContent(
                  lift.studentDisplayName, value: MeetStyle.kg(result.best(lift), missing: "×"))
              }
            }
          }.padding().background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 16))
        }
      }.padding()
    }
    .background(Color.MeetPR.bgBase)
    .safeAreaInset(edge: .bottom) {
      MeetAction(title: meetText(.edit), icon: "pencil", secondary: true, action: edit).padding()
    }
  }
}

struct MeetRecordStrip: View {
  let message: String
  var body: some View {
    Label(message, systemImage: "crown.fill").font(.subheadline.bold())
      .foregroundStyle(Color.MeetPR.goldText).padding(10)
      .frame(maxWidth: .infinity).background(MeetStyle.warm, in: .rect(cornerRadius: 12))
  }
}

struct MeetArchivePage: View {
  let detail: MeetResultDetail
  let medal: String
  let viewDetails: () -> Void
  let done: () -> Void

  var body: some View {
    let result = detail.summary
    ScrollView {
      VStack(spacing: 16) {
        Image(medal, bundle: .module).resizable().scaledToFit().frame(height: 216)
          .accessibilityHidden(true)
        Text(meetText(.archived)).font(.title.bold())
        HStack {
          if let place = result.place { MeetPlaceBadge(place: place) }
          Text(result.name + (result.place.map { " · " + meetText(.rank, String($0)) } ?? ""))
        }
        MeetTotalNumber(
          value: result.resultWeight, event: result.meetEvent, spellsMissing: true, hero: true)
        Text(result.meetEvent.resultTitle).font(.caption)
        if result.meetEvent == .threeLift { MeetLiftLine(summary: result) }
        if result.resultWeight != nil {
          if let points = MeetStyle.gl(result.points) {
            Text(points).font(.caption).foregroundStyle(.secondary)
          }
          if detail.isRecord {
            MeetRecordStrip(
              message: [result.meetEvent.newRecordTitle, MeetStyle.delta(detail.previousDelta)]
                .compactMap { $0 }.joined(separator: " · "))
          }
        }
      }.padding().frame(maxWidth: .infinity)
    }
    .safeAreaInset(edge: .bottom) {
      VStack(spacing: 8) {
        MeetAction(title: meetText(.view), action: viewDetails)
        Button(meetText(.done), action: done).frame(minHeight: 44)
      }.padding()
    }.background(Color.MeetPR.bgBase)
  }
}

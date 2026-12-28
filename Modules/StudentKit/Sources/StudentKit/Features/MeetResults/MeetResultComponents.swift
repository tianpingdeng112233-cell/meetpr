import CoreModels
import DesignSystem
import SwiftUI

enum MeetStyle {
  static let warm = Color.MeetPR.reviewHeroTop

  static func kg(_ value: String?, missing: String = "—") -> String {
    value.flatMap(Double.init)?.formatted(.number.precision(.fractionLength(0...2))) ?? missing
  }

  static func gl(_ value: String?) -> String? {
    value.flatMap(Double.init).map { "GL " + $0.formatted(.number.precision(.fractionLength(2))) }
  }

  static func delta(_ value: String?) -> String? {
    value.flatMap(Double.init).map {
      meetText(.delta, ($0 >= 0 ? "+" : "−") + abs($0).formatted())
    }
  }
}

struct MeetAction: View {
  let title: String
  var icon: String?
  var secondary = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack {
        if let icon { Image(systemName: icon) }
        Text(title).bold()
      }
      .frame(maxWidth: .infinity, minHeight: 52)
    }
    .buttonStyle(MeetPrimaryStyle(secondary: secondary))
  }
}

struct MeetPlaceBadge: View {
  let place: Int
  var body: some View {
    Text(String(place)).font(.headline.monospacedDigit())
      .padding(5).frame(minWidth: 32, minHeight: 32)
      .foregroundStyle(Color.MeetPR.goldText).background(Color.MeetPR.goldSoft, in: .circle)
      .accessibilityLabel(meetText(.rank, String(place)))
  }
}

struct MeetLights: View {
  let lights: String
  var body: some View {
    HStack(spacing: 3) {
      ForEach(Array(lights.enumerated()), id: \.offset) { _, light in
        MeetLight(white: light == "w", size: 9)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(lights.map { meetText($0 == "w" ? .white : .red) }.joined(separator: ", "))
  }
}

struct MeetLight: View {
  let white: Bool
  let size: CGFloat
  var body: some View {
    Circle()
      .fill(white ? Color.white : Color(red: 240 / 255, green: 68 / 255, blue: 56 / 255))
      .overlay {
        if white {
          Circle().strokeBorder(
            Color(red: 138 / 255, green: 145 / 255, blue: 156 / 255), lineWidth: 1.5)
        }
      }
      .frame(width: size, height: size)
      .shadow(color: .black.opacity(white ? 0.14 : 0), radius: 1, y: 1)
  }
}

struct MeetEntryCard: View {
  @Environment(MeetResultStore.self) private var store: MeetResultStore?
  var reminder = false

  var body: some View {
    if let store, let list = store.list {
      TimelineView(.periodic(from: .now, by: 60)) { context in
        let presentation = MeetEntryPresentation(
          resultCount: list.items.count, target: list.target,
          today: DateOnly.string(from: context.date))
        if reminder {
          if let target = list.target,
            presentation.reminds(firstRun: store.firstRun, dismissed: store.dismissed)
          {
            VStack(spacing: 14) {
              HStack {
                Image(systemName: "trophy").foregroundStyle(Color.MeetPR.goldText)
                VStack(alignment: .leading) {
                  Text(meetText(.thanks)).font(.headline)
                  Text(Self.subtitle(target)).font(.caption)
                }
                Spacer()
                Button {
                  store.dismissReminder(for: target.competitionDate)
                } label: {
                  Image(systemName: "xmark").frame(width: 44, height: 44)
                }
                .tint(Color.MeetPR.goldText)
                .accessibilityLabel(meetText(.close))
              }
              MeetAction(title: meetText(.log)) { store.entry = .target(target) }
            }
            .padding().background(MeetStyle.warm, in: .rect(cornerRadius: 20))
            .overlay {
              RoundedRectangle(cornerRadius: 20).strokeBorder(Color.MeetPR.gold500.opacity(0.22))
            }
          }
        } else {
          Button {
            if presentation.row == .pending, let target = list.target {
              store.entry = .target(target)
            } else {
              store.entry = .list
            }
          } label: {
            HStack {
              Image(systemName: "trophy").foregroundStyle(Color.MeetPR.goldText)
              VStack(alignment: .leading, spacing: 4) {
                Text(meetText(.mine)).font(.headline)
                Text(subtitle(list, row: presentation.row)).font(.caption).foregroundStyle(
                  .secondary)
              }
              Spacer()
              if presentation.row == .pending {
                Circle().fill(Color.MeetPR.gold500).frame(width: 6, height: 6)
                Text(meetText(.pending)).font(.caption.bold()).foregroundStyle(
                  Color.MeetPR.goldText)
              } else if presentation.row == .results {
                if list.best == nil && !list.highlights.isEmpty {
                  ForEach(list.highlights) { meet in
                    VStack(alignment: .trailing, spacing: 2) {
                      Text(meet.meetEvent.resultTitle).font(.caption)
                      Text(MeetStyle.kg(meet.resultWeight)).font(.title3.bold().monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.7)
                    }
                  }
                } else {
                  Text(MeetStyle.kg(list.best?.totalKg)).font(.title2.bold().monospacedDigit())
                }
              }
              Image(systemName: "chevron.right").font(.caption.bold())
            }
            .padding().background(MeetStyle.warm, in: .rect(cornerRadius: 16))
          }.buttonStyle(.plain)
        }
      }
    }
  }

  private static func subtitle(_ target: MeetTarget, short: Bool = false) -> String {
    let date = short ? String(target.competitionDate.suffix(5)) : target.competitionDate
    let weightClass = target.targetWeightClass?.replacing(" · ", with: " ")
    let label =
      short && target.meetEvent != .threeLift
      ? weightClass?.replacing(" kg", with: "") : weightClass
    return [date, label, target.meetEvent.shortName].compactMap { $0 }.joined(
      separator: " · ")
  }

  private func subtitle(_ list: MeetResultList, row: MeetEntryPresentation.Row) -> String {
    switch row {
    case .pending: list.target.map { Self.subtitle($0, short: true) } ?? ""
    case .empty: meetText(.recordOne)
    case .results:
      [
        list.items.count == 1 ? meetText(.one) : meetText(.count, String(list.items.count)),
        MeetStyle.gl(list.best?.glPoints),
      ].compactMap { $0 }.joined(separator: " · ")
    }
  }
}

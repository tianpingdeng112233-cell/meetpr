import CoreModels
import DesignSystem
import SwiftUI

struct MeetChartMarker: Identifiable, Equatable {
  let id: UUID
  let date: Date
  let value: Double
  let label: String

  static func markers(
    in results: [MeetResultSummary], family: LiftFamily?, range: GrowthTimeRange,
    today: Date = .now
  ) -> [Self] {
    let days: Int?
    switch range {
    case .all: days = nil
    case .thirtyDays: days = E1RMPolicy.rollingWindowDays
    case .ninetyDays: days = 90
    }
    let start = days.flatMap {
      Calendar.current.date(byAdding: .day, value: -$0, to: Calendar.current.startOfDay(for: today))
    }
    return results.compactMap { result in
      let weight = family.map { result.best($0) } ?? result.totalKg
      guard let date = DateOnly.date(from: result.meetDate), start.map({ date >= $0 }) ?? true,
        let value = weight.flatMap(Double.init)
      else { return nil }
      let title = family?.studentDisplayName ?? meetText(.total)
      let label =
        String(result.meetDate.suffix(5)).replacing("-", with: "/") + " " + result.name
        + " · " + title + " " + value.formatted() + " kg"
      return Self(id: result.id, date: date, value: value, label: label)
    }
  }
}

struct MeetMarkerButton: View {
  let marker: MeetChartMarker
  let select: () -> Void

  var body: some View {
    Button(action: select) {
      Circle().fill(Color.MeetPR.surfaceCard)
        .overlay { Circle().strokeBorder(Color.MeetPR.gold500, lineWidth: 2) }
        .frame(width: 10, height: 10).frame(width: 30, height: 30).contentShape(.rect)
    }.buttonStyle(.plain).accessibilityLabel(marker.label)
  }
}

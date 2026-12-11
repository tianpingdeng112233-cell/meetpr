import DesignSystem
import SwiftUI

struct MeetTrendCard: View {
  let meets: [MeetResultSummary]
  let open: (UUID) -> Void
  @State private var metric = MeetTrend.Metric.total

  var body: some View {
    let trend = MeetTrend(meets, metric: metric)
    if trend.isVisible {
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text(meetText(.trend)).font(.headline)
          Spacer()
          if trend.showsMetricPicker {
            HStack(spacing: 0) {
              metricButton(.total, title: meetText(.total))
              metricButton(.glPoints, title: meetText(.glPoints))
            }
            .padding(.horizontal, 3)
            .background {
              Capsule().fill(Color.MeetPR.surfaceKey).padding(.vertical, 4)
            }
          }
        }
        .padding(.horizontal, 16)
        MeetTrendChart(trend: trend, open: open)
      }
      .padding(.top, 16).padding(.bottom, 12)
      .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 20))
      .onDisappear { metric = .total }
    }
  }

  private func metricButton(_ choice: MeetTrend.Metric, title: String) -> some View {
    let selected = choice == metric
    return Button {
      metric = choice
    } label: {
      Text(title).font(.subheadline.weight(.semibold))
        .padding(.vertical, 5).padding(.horizontal, 12)
        .foregroundStyle(selected ? Color.MeetPR.ctaText : Color.MeetPR.textSecondary)
        .background(selected ? Color.MeetPR.ctaBackground : .clear, in: .capsule)
        .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

private struct MeetTrendChart: View {
  let trend: MeetTrend
  let open: (UUID) -> Void
  @ScaledMetric(relativeTo: .caption) private var height: CGFloat = 150
  @ScaledMetric(relativeTo: .caption) private var inset: CGFloat = 34

  var body: some View {
    GeometryReader { geometry in
      let width = geometry.size.width
      if trend.isScrollable {
        let step = max(72, (width - 2 * inset) / 4)
        ScrollView(.horizontal) {
          plot(width: 2 * inset + CGFloat(trend.points.count - 1) * step)
        }
        .scrollIndicators(.hidden)
        .defaultScrollAnchor(.trailing)
        .overlay(alignment: .leading) {
          LinearGradient(
            colors: [Color.MeetPR.surfaceCard, .clear], startPoint: .leading,
            endPoint: .trailing
          )
          .frame(width: 28).allowsHitTesting(false).accessibilityHidden(true)
        }
      } else {
        plot(width: width)
      }
    }
    .frame(height: height)
  }

  private func plot(width: CGFloat) -> some View {
    let values = trend.points.map(\.value)
    let lowest = values.min() ?? 0
    let span = (values.max() ?? lowest) - lowest
    let step = (width - 2 * inset) / CGFloat(values.count - 1)
    let locations = values.enumerated().map { index, value in
      let fraction = span > 0 ? (value - lowest) / span : 0.5
      return CGPoint(x: inset + CGFloat(index) * step, y: height * (112 - 82 * fraction) / 150)
    }

    return ZStack(alignment: .topLeading) {
      Canvas { context, _ in
        guard let first = locations.first, let last = locations.last else { return }
        var line = Path()
        line.addLines(locations)
        var area = line
        let baseline = height * 0.84
        area.addLine(to: CGPoint(x: last.x, y: baseline))
        area.addLine(to: CGPoint(x: first.x, y: baseline))
        area.closeSubpath()
        context.fill(
          area,
          with: .linearGradient(
            Gradient(colors: [Color.MeetPR.gold500.opacity(0.16), .clear]),
            startPoint: CGPoint(x: 0, y: height * 0.2), endPoint: CGPoint(x: 0, y: baseline)))
        context.stroke(
          line, with: .color(Color.MeetPR.chartLine),
          style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
      }.accessibilityHidden(true)
      ForEach(trend.points.indices, id: \.self) { index in
        let point = trend.points[index]
        let location = locations[index]
        MeetTrendMark(
          point: point, metric: trend.metric, best: point.id == trend.maximumID,
          location: location, labelWidth: min(step, 2 * inset), height: height, open: open)
      }
    }
    .frame(width: width, height: height)
  }
}

private struct MeetTrendMark: View {
  let point: MeetTrend.Point
  let metric: MeetTrend.Metric
  let best: Bool
  let location: CGPoint
  let labelWidth: CGFloat
  let height: CGFloat
  let open: (UUID) -> Void

  var body: some View {
    let label = point.value.formatted(
      metric == .glPoints
        ? .number.precision(.fractionLength(2)) : .number.precision(.fractionLength(0...2)))
    let month = point.meet.meetDate.dropFirst(2).prefix(5).replacing("-", with: ".")
    Text(label)
      .font(best ? .caption.bold().monospacedDigit() : .caption2.monospacedDigit())
      .foregroundStyle(best ? Color.MeetPR.goldText : Color.MeetPR.textSecondary)
      .lineLimit(1).minimumScaleFactor(0.7).frame(width: labelWidth)
      .position(x: location.x, y: location.y - height * 0.12).accessibilityHidden(true)
    Text(month).font(.caption2.monospacedDigit()).foregroundStyle(Color.MeetPR.textTertiary)
      .position(x: location.x, y: height * 0.93).accessibilityHidden(true)
    Button {
      open(point.id)
    } label: {
      Circle().fill(best ? Color.MeetPR.gold500 : Color.MeetPR.surfaceCard)
        .overlay {
          Circle().strokeBorder(
            best ? Color.MeetPR.surfaceCard : Color.MeetPR.chartLine, lineWidth: 2)
        }
        .frame(width: best ? 14 : 10, height: best ? 14 : 10)
        .frame(width: 44, height: 44).contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityLabel([point.meet.name, point.meet.meetDate, label].joined(separator: ", "))
    .position(location)
  }
}

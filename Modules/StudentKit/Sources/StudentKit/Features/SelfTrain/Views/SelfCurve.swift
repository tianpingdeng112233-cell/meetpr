import DesignSystem
import SwiftUI

/// Signed slopes with a weighted harmonic mean keep each segment within its endpoints.
struct SelfCurve: Shape {
  let positions: [Double]
  let values: [Double]
  var fill = false
  var extend = true

  func point(_ index: Int, in rect: CGRect) -> CGPoint {
    let x = rect.minX + positions[index] * rect.width
    var start = CGPoint.zero
    var y = rect.midY
    // The x controls are at thirds, so the cubic parameter is linear in time.
    func evaluate(_ element: Path.Element) {
      switch element {
      case .move(let point): start = point
      case .curve(let end, let first, let second):
        if x >= start.x && x <= end.x && end.x > start.x {
          let fraction = (x - start.x) / (end.x - start.x)
          let inverse = 1 - fraction
          y =
            inverse * inverse * inverse * start.y + 3 * inverse * inverse * fraction * first.y
            + 3 * inverse * fraction * fraction * second.y + fraction * fraction * fraction * end.y
        }
        start = end
      default: break
      }
    }
    path(in: rect).forEach(evaluate)
    return CGPoint(x: x, y: y)
  }

  private var samples: [Int] {
    func bucket(_ index: Int) -> Int { Int((positions[index] * 14).nextUp) }
    return positions.indices.filter { index in
      index == 0 || index == positions.count - 1 || bucket(index) != bucket(index + 1)
    }
  }

  func path(in rect: CGRect) -> Path {
    var path = Path()
    guard rect.width > 0, positions.count > 1 else { return path }
    let high = values.max() ?? 1
    let low = values.min() ?? 0
    let points = samples.map { index in
      let height = high > low ? (high - values[index]) / (high - low) : 0.5
      return CGPoint(
        x: rect.minX + positions[index] * rect.width,
        y: rect.minY + height * (rect.height - 22))
    }
    guard let first = points.first, let last = points.last else { return path }
    let widths = zip(points, points.dropFirst()).map { max(0.0001, $1.x - $0.x) }
    let slopes = widths.indices.map { (points[$0 + 1].y - points[$0].y) / widths[$0] }
    var tangents = slopes + [slopes.last ?? 0]
    for index in 1..<slopes.count {
      let left = slopes[index - 1]
      let right = slopes[index]
      let before = widths[index - 1]
      let after = widths[index]
      tangents[index] =
        left * right <= 0
        ? 0 : 3 * (before + after) / ((2 * after + before) / left + (after + 2 * before) / right)
    }
    path.move(to: first)
    for index in slopes.indices {
      let start = points[index]
      let end = points[index + 1]
      let step = widths[index] / 3
      path.addCurve(
        to: end,
        control1: CGPoint(x: start.x + step, y: start.y + tangents[index] * step),
        control2: CGPoint(x: end.x - step, y: end.y - tangents[index + 1] * step))
    }
    let end = extend ? rect.maxX : last.x
    path.addLine(to: CGPoint(x: end, y: last.y))
    if fill {
      path.addLine(to: CGPoint(x: end, y: rect.maxY))
      path.addLine(to: CGPoint(x: first.x, y: rect.maxY))
      path.closeSubpath()
    }
    return path
  }
}

struct SelfCurveView: View {
  let plot: SelfPlot
  var selected: SelfPoint?
  var mini = false
  var body: some View {
    let values = plot.points.map(\.value)
    let extend = !mini && values.last != 0
    let stroke = SelfCurve(positions: plot.positions, values: values, extend: extend)
    let color = Color.MeetPR.gold500
    GeometryReader { proxy in
      let width = proxy.size.width
      let height = proxy.size.height
      ZStack(alignment: .topLeading) {
        SelfCurve(positions: plot.positions, values: values, fill: true, extend: extend)
          .fill(
            LinearGradient(
              colors: [color.opacity(0.32), color.opacity(0)], startPoint: .top, endPoint: .bottom))
        stroke.stroke(color, style: StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round))
        if let index = plot.points.firstIndex(where: { $0.day == selected?.day })
          ?? plot.points.indices.last
        {
          let point = stroke.point(index, in: CGRect(x: 0, y: 0, width: width, height: height))
          let marker = selected == nil && extend ? width : point.x
          if selected != nil {
            Rectangle().fill(color.opacity(0.5)).frame(width: 1.5, height: height).offset(x: marker)
          }
          Circle().fill(color).frame(width: 11, height: 11)
            .overlay { Circle().stroke(Color.MeetPR.surfaceCard, lineWidth: 2.5) }
            .background(Circle().fill(color.opacity(0.16)).padding(-5))
            .position(x: marker, y: point.y)
        }
      }
    }.accessibilityHidden(true)
  }
}

struct SelfGhost: View {
  var single = false
  var body: some View {
    let values: [Double] = [0, 0.08, 0.3, 0.4, 0.45, 0.8, 1]
    let positions: [Double] = [0, 0.12, 0.29, 0.4, 0.53, 0.8, 1]
    ZStack(alignment: .bottomLeading) {
      SelfCurve(positions: positions, values: values, fill: true).fill(Color.MeetPR.bgBase)
      SelfCurve(positions: positions, values: values)
        .stroke(
          Color.MeetPR.textMuted.opacity(0.4),
          style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 8]))
      if single {
        Circle().fill(Color.MeetPR.gold500).frame(width: 10, height: 10).offset(x: -5, y: -17)
      }
    }.accessibilityHidden(true)
  }
}

struct SelfAxis: View {
  let plot: SelfPlot
  @Environment(\.dynamicTypeSize) private var size
  var body: some View {
    GeometryReader { proxy in
      let width = proxy.size.width
      Divider()
      let marks = ticks
      ForEach(marks.indices, id: \.self) { index in
        let tick = marks[index]
        let x = tick.value * width
        let leading = x < 12
        // Ticks run newest to oldest. Keep each label inside its neighbours' midpoints.
        let left = index + 1 < marks.count ? (x + marks[index + 1].value * width) / 2 + 1 : 0
        let right = index > 0 ? (x + marks[index - 1].value * width) / 2 - 1 : width
        let available = right - (leading ? x : left)
        let labelWidth = min(size.isAccessibilitySize ? 90.0 : 50.0, max(1, available))
        let origin = max(left, min(right - labelWidth, x - labelWidth / 2))
        Rectangle().fill(Color.MeetPR.borderStrong).frame(width: 1, height: 5).offset(x: x)
        Text(tick.day).lineLimit(1).minimumScaleFactor(0.5)
          .font(.MeetPR.body(size: 12.5)).foregroundStyle(Color.MeetPR.textMuted)
          .frame(width: labelWidth, alignment: leading ? .leading : .center)
          .offset(x: leading ? x : origin, y: 11)
      }
    }.frame(height: size.isAccessibilitySize ? 64 : 38).accessibilityHidden(true)
  }

  private var ticks: [SelfPoint] {
    guard let first = plot.points.first else { return [] }
    let start = SelfClock.date(first.day)
    let end = SelfClock.date(plot.today)
    let calendar = Calendar.current
    let count = calendar.dateComponents([.month], from: start, to: end).month ?? 0
    let step = max(1, Int(ceil(Double(count + 1) / (size.isAccessibilitySize ? 2 : 6))))
    let span = Double(max(1, SelfClock.distance(start, end)))
    return stride(from: 0, through: count, by: step).compactMap { offset in
      guard let month = calendar.date(byAdding: .month, value: -offset, to: end),
        let tick = calendar.dateInterval(of: .month, for: month)?.start, tick >= start
      else { return nil }
      let name =
        calendar.component(.month, from: tick) == 1
        ? tick.formatted(.dateTime.year()) : tick.formatted(.dateTime.month(.abbreviated))
      return SelfPoint(day: name, value: Double(SelfClock.distance(start, tick)) / span)
    }
  }
}

import AVFoundation
import ChatUI
import SwiftUI

private func speedText(_ value: Double) -> String {
  value.formatted(.number.precision(.fractionLength(2)))
}

struct BarSpeedOverlay: View {
  let result: BarSpeedResult
  let time: Double
  let aspect: CGSize

  var body: some View {
    let rep = result.reps.last { $0.start <= time }
    let visible = rep.flatMap { time <= $0.end + 1 ? $0 : nil }
    let points =
      visible.map { rep in
        result.frames.filter { $0.valid && $0.time >= rep.start && $0.time <= min(time, rep.end) }
      } ?? []
    GeometryReader { proxy in
      if let visible, let point = points.last, aspect.width > 0, aspect.height > 0 {
        let rect = AVMakeRect(
          aspectRatio: aspect, insideRect: CGRect(origin: .zero, size: proxy.size))
        let center = CGPoint(
          x: rect.minX + rect.width * point.x, y: rect.minY + rect.height * point.y)
        Canvas { context, _ in
          var last: CGPoint?
          for frame in points {
            let next = CGPoint(
              x: rect.minX + rect.width * frame.x, y: rect.minY + rect.height * frame.y)
            let rising = frame.time > visible.bottom
            if let last {
              var path = Path()
              path.move(to: last)
              path.addLine(to: next)
              context.stroke(
                path, with: .color(rising ? SpeedPalette.gold : .white),
                style: StrokeStyle(lineWidth: rising ? 3 : 2, lineCap: .round))
            }
            last = next
          }
        }
        Circle().fill(SpeedPalette.gold).overlay { Circle().stroke(.black) }
          .frame(width: 10, height: 10).position(center)
        if time >= visible.bottom && time < visible.top {
          Text(speedText(point.velocity) + " " + SpeedCopy.speedUnit.text)
            .font(.system(.caption, design: .monospaced).bold())
            .foregroundStyle(SpeedPalette.gold).padding(6)
            .background(SpeedPalette.dim, in: .capsule)
            .overlay { Capsule().stroke(SpeedPalette.gold.opacity(0.7)) }
            .position(x: center.x + (center.x > rect.midX ? -65 : 65), y: center.y)
        }
      }
    }
    .overlay(alignment: .topTrailing) {
      SpeedMiniCharts(
        result: result, time: time, rep: visible, points: points
      )
      .padding(.trailing, 12).padding(.top, 76)
    }
    .dynamicTypeSize(...DynamicTypeSize.large)
    .allowsHitTesting(false)
  }
}

private struct SpeedMiniCharts: View {
  let result: BarSpeedResult
  let time: Double
  let rep: BarSpeedResult.Rep?
  let points: [BarSpeedResult.Frame]

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      VStack(spacing: 4) {
        HStack {
          Text(SpeedCopy.speed.text)
          Spacer(minLength: 2)
          Text(speedText(points.last?.velocity ?? 0)).foregroundStyle(SpeedPalette.gold)
        }
        Canvas { context, size in
          guard let rep else { return }
          let span = max(0.01, rep.end - rep.start)
          var last: CGPoint?
          for point in points {
            let next = CGPoint(
              x: (point.time - rep.start) / span * size.width,
              y: size.height * (0.5 - max(-1, min(1, point.velocity / 1.5)) * 0.47))
            if let last {
              var line = Path()
              line.move(to: last)
              line.addLine(to: next)
              let tint = point.time > rep.bottom ? SpeedPalette.gold : Color.white
              context.stroke(line, with: .color(tint), lineWidth: 2)
            }
            last = next
          }
        }
        .frame(height: 44)
        .background { Rectangle().fill(.white.opacity(0.22)).frame(height: 1) }
      }
      .padding(10).background(SpeedPalette.dim, in: .rect(cornerRadius: 14))
      VStack(alignment: .leading, spacing: 4) {
        Text(SpeedCopy.reps.text)
        let peak = max(0.01, result.reps.map(\.mean).max() ?? 1)
        HStack(alignment: .bottom, spacing: 2) {
          ForEach(result.reps.indices, id: \.self) { index in
            let item = result.reps[index]
            VStack(spacing: 3) {
              if time >= item.top {
                Text(speedText(item.mean).replacing("0.", with: "."))
                  .lineLimit(1).minimumScaleFactor(0.5)
                RoundedRectangle(cornerRadius: 3).fill(SpeedPalette.gold)
                  .frame(height: 44 * max(0, item.mean / peak))
              }
            }.frame(maxWidth: .infinity)
          }
        }.frame(height: 62, alignment: .bottom)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(10).background(SpeedPalette.dim, in: .rect(cornerRadius: 14))
    }
    .frame(width: 130)
    .font(.caption.bold()).monospacedDigit().foregroundStyle(.white)
  }
}

extension VideoBadgeInfo {
  var speedBadge: Self {
    .init(
      exerciseName: exerciseName, weightKg: weightKg, rpe: rpe, setOrdinal: setOrdinal)
  }
}

struct BarSpeedBadge: View {
  let badge: VideoBadgeInfo
  let size: CGSize
  let result: BarSpeedResult
  let time: Double
  @Binding var expanded: Bool

  var body: some View {
    let completed = result.reps.lastIndex { $0.top <= time }
    let speed = VideoBadgeSpeed(
      reading: completed.map { index in
        (
          SpeedCopy.rep.text.replacing("%lld", with: String(index + 1)),
          speedText(result.reps[index].mean)
        )
      },
      unit: SpeedCopy.speedUnit.text, weightUnit: SpeedCopy.weightUnit.text,
      fill: result.fill(at: time),
      flash: completed.map { time - result.reps[$0].top < 0.4 } ?? false)
    VideoBadgeOverlay(info: badge.speedBadge, isExpanded: $expanded, size: size, speed: speed)
      .dynamicTypeSize(...DynamicTypeSize.large)
  }
}

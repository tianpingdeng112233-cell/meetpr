import DesignSystem
import SwiftUI

/// The fixed example in both video tutorials. No student frames are used.
struct VideoDemoScene: View {
  let depth: Double
  var waitingOffset: Double?

  var body: some View {
    Canvas { context, size in
      let thumbnail = size.width < 100
      let scale = thumbnail ? size.height / 450 : size.width / 469
      context.translateBy(x: size.width / 2, y: thumbnail ? 0 : 92 * scale)
      context.scaleBy(x: scale, y: scale)
      let drawing = GymDrawing(context: context)
      drawing.draw(depth: depth, waitingOffset: waitingOffset)
    }
    .clipped()
  }
}

private struct GymDrawing {
  let context: GraphicsContext

  func draw(depth: Double, waitingOffset: Double?) {
    let hip = 226 + 54 * depth
    let shoulder = hip - 84
    let bar = waitingOffset == nil ? shoulder - 5 : 155
    box(-300, -200, 600, 650, .MeetPR.videoStageBorder)
    box(-300, -200, 600, 270, .MeetPR.videoStageFill)
    for x in [-180.0, -82, 16, 114] {
      box(x, 92, 84, 104, .MeetPR.chartLine.opacity(0.38))
    }
    box(-300, 318, 600, 140, .MeetPR.videoStageFill)
    box(-300, 318, 600, 3, .MeetPR.chartLine.opacity(0.3))
    box(-98, 70, 196, 11, .MeetPR.surfaceFocus)
    for side in [-1.0, 1.0] {
      box(side * 92 - 6, 70, 12, 262, .MeetPR.surfaceFocus)
    }
    box(-182, bar - 3, 365, 7, .MeetPR.chartLine)
    for side in [-1.0, 1.0] {
      box(side * 128 - 8, bar - 59, 16, 119, .MeetPR.plate25Gradient[3])
      box(side * 146 - 7, bar - 59, 14, 119, .MeetPR.plate20Gradient[3])
      box(side * 160 - 5, bar - 29, 9, 59, .MeetPR.plate15Gradient[3])
    }
    if let waitingOffset {
      person(center: waitingOffset, hip: 246, knee: 14, waiting: true)
    } else {
      person(center: 0, hip: hip, knee: 30 + 34 * depth, waiting: false)
    }
  }

  private func person(center: Double, hip: Double, knee: Double, waiting: Bool) {
    let shoulder = hip - 84
    let skin = Color.MeetPR.goldMuted
    for side in [-1.0, 1.0] {
      let ankle = center + side * (waiting ? 13 : 36)
      line(
        (center + side * 15, hip), (center + side * knee, (hip + 330) / 2), (ankle, 330),
        width: 23, color: .MeetPR.ctaFill)
      line((ankle, 334), (ankle + side * 12, 336), width: 13, color: .MeetPR.inkOnCTAFill)
      let hand = waiting ? (center + side * 35, hip) : (center + side * 62, shoulder - 4)
      line(
        (center + side * 32, shoulder), (center + side * (waiting ? 38 : 58), shoulder + 34),
        hand, width: 12, color: skin)
    }
    let half = waiting ? 26.0 : 33.0
    let shirt = Path { path in
      path.move(to: CGPoint(x: center - half, y: shoulder))
      path.addQuadCurve(
        to: CGPoint(x: center + half, y: shoulder), control: CGPoint(x: center, y: shoulder - 10))
      path.addLine(to: CGPoint(x: center + 21, y: hip + 6))
      path.addLine(to: CGPoint(x: center - 21, y: hip + 6))
      path.closeSubpath()
    }
    context.fill(shirt, with: .color(.MeetPR.gold700))
    context.stroke(
      shirt, with: .color(.MeetPR.gold700), style: StrokeStyle(lineWidth: 12, lineJoin: .round))
    if !waiting { box(center - 25, hip - 24, 50, 16, .MeetPR.holdTrack) }
    let head = CGRect(x: center - 18, y: shoulder - 49, width: 36, height: 36)
    context.fill(Path(ellipseIn: head), with: .color(skin))
    let hair = Path { path in
      path.addArc(
        center: CGPoint(x: center, y: shoulder - 34), radius: 18,
        startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
      path.addQuadCurve(
        to: CGPoint(x: center - 18, y: shoulder - 34),
        control: CGPoint(x: center, y: shoulder - 43))
    }
    context.fill(hair, with: .color(.MeetPR.holdTrack))
  }

  private func line(_ points: (Double, Double)..., width: Double, color: Color) {
    var path = Path()
    path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
    context.stroke(
      path, with: .color(color),
      style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
  }

  private func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ color: Color) {
    let rect = CGRect(x: x, y: y, width: width, height: height)
    context.fill(Path(roundedRect: rect, cornerRadius: MeetPRRadius.micro), with: .color(color))
  }
}

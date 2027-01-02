import DesignSystem
import SwiftUI

extension UpdateNote.Demo {
  var duration: TimeInterval {
    switch self {
    case .dates: 6.2
    case .history: 5.6
    case .picker: 5.2
    case .failure, .daySkip: 6
    case .videoLength: 6.4
    }
  }
}

struct UpdatePreview: View {
  let demo: UpdateNote.Demo
  let playing: Bool

  var body: some View {
    Color.MeetPR.bgBase
      .aspectRatio(393 / 450, contentMode: .fit)
      .overlay {
        GeometryReader { proxy in
          Group {
            if playing {
              UpdatePlayback(demo: demo)
            } else {
              UpdateFrame(demo: demo, progress: 0.66)
            }
          }
          .frame(width: 393, height: 450)
          .scaleEffect(proxy.size.width / 393, anchor: .topLeading)
        }
      }
      .clipShape(.rect(cornerRadius: 16))
      .overlay {
        RoundedRectangle(cornerRadius: 16).strokeBorder(Color.MeetPR.borderDefault)
      }
      .dynamicTypeSize(.large)
      .accessibilityHidden(true)
      .allowsHitTesting(false)
  }
}

private struct UpdatePlayback: View {
  let demo: UpdateNote.Demo
  @State private var start = Date.now

  var body: some View {
    TimelineView(.animation(minimumInterval: 1 / 30)) { tick in
      let elapsed = max(0, tick.date.timeIntervalSince(start))
      UpdateFrame(
        demo: demo, progress: elapsed.truncatingRemainder(dividingBy: demo.duration) / demo.duration
      )
    }
  }
}

private struct UpdateFrame: View {
  let demo: UpdateNote.Demo
  let progress: Double

  var body: some View {
    switch demo {
    case .dates: UpdateDatesDemo(progress: progress)
    case .history: UpdateHistoryDemo(progress: progress)
    case .picker: UpdatePickerDemo(progress: progress)
    case .failure: UpdateFailureDemo(progress: progress)
    case .videoLength: UpdateVideoDemo(progress: progress)
    case .daySkip: UpdateSkipDemo(progress: progress)
    }
  }
}

func updateEase(_ progress: Double, _ start: Double, _ end: Double) -> Double {
  let fraction = min(1, max(0, (progress - start) / (end - start)))
  return (1 - cos(.pi * fraction)) / 2
}

struct UpdateTouch: View {
  var body: some View {
    Circle().fill(Color.MeetPR.textPrimary.opacity(0.22))
      .overlay { Circle().strokeBorder(Color.MeetPR.surfaceCard, lineWidth: 2) }
      .frame(width: 34, height: 34)
  }
}

extension View {
  func updateTap(_ progress: Double, _ start: Double, _ end: Double, _ fade: Double) -> some View {
    let distance = 1 - updateEase(progress, start, end)
    let opacity =
      updateEase(progress, start - 0.02, start + 0.03)
      - updateEase(progress, fade, fade + 0.04)
    return overlay {
      UpdateTouch().offset(x: 4 + distance * 34, y: 8 + distance * 46).opacity(opacity)
    }
  }
}

struct UpdatePill: View {
  let text: String
  var symbol: String?
  var selected = false
  var small = false
  var dropdown = false

  var body: some View {
    HStack(spacing: 7) {
      if let symbol { Image(systemName: symbol) }
      Text(text)
      if dropdown { Image(systemName: "chevron.down").font(.caption) }
    }
    .font(.MeetPR.body(size: small ? 14 : 15.5, weight: .semibold))
    .foregroundStyle(selected ? Color.MeetPR.workoutActionText : Color.MeetPR.textPrimary)
    .padding(.horizontal, small ? 13 : 15)
    .frame(height: small ? 34 : 41)
    .background(selected ? Color.MeetPR.workoutAction : Color.MeetPR.surfaceCard, in: .capsule)
    .overlay {
      Capsule().strokeBorder(
        selected ? Color.MeetPR.gold500 : Color.MeetPR.borderDefault, lineWidth: selected ? 1.5 : 1)
    }
  }
}

func updateWords(_ key: StudentStrings.Key) -> [String] {
  StudentStrings.localized(key).components(separatedBy: "|")
}

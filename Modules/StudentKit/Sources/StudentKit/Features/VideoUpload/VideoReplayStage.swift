import ChatUI
import DesignSystem
import SwiftUI

struct VideoReplayStage: View {
  let playback: SetEntryVideoPlayer
  let badge: VideoBadgeInfo?
  let saveButton: VideoBadgeSaveButton?
  let errorMessage: String?
  let close: () -> Void
  let retry: () -> Void
  @State private var size = CGSize.zero
  @State private var expanded = true
  @Environment(\.scenePhase) private var phase

  var body: some View {
    ZStack {
      Color.black
      if let errorMessage {
        VStack(spacing: 12) {
          Text(errorMessage).multilineTextAlignment(.center)
          Button(StudentStrings.localized(.videoAttachmentSection002), action: retry)
            .frame(minHeight: MeetPRSpacing.minimumHitTarget)
        }
        .padding()
      } else if playback.player != nil {
        SetEntryVideoSurface(playback: playback, role: .expanded)
          .allowsHitTesting(false)
        Button(action: playback.togglePlayback) {
          ZStack {
            Color.clear
            if !playback.state.isPlaying {
              Image(systemName: "play.fill")
                .font(.title)
                .frame(width: 68, height: 68)
                .background(.black.opacity(0.5), in: .circle)
            }
          }
          .contentShape(.rect)
        }
        .accessibilityLabel(
          StudentStrings.localized(
            playback.state.isPlaying ? .setEntryVideoPause : .setEntryVideoPlay)
        )
        .accessibilityIdentifier("videoReplay.toggle")
      } else {
        ProgressView().tint(.white)
      }
    }
    .ignoresSafeArea(edges: .top)
    .overlay(alignment: .top) {
      VideoReplayHeader(playback: playback, saveButton: saveButton, close: close)
    }
    .overlay(alignment: .bottom) {
      VStack(alignment: .leading, spacing: 16) {
        if let badge, badge.hasContent, errorMessage == nil {
          VideoBadgeOverlay(info: badge, isExpanded: $expanded, size: size)
        }
        HStack(spacing: 12) {
          Text(Duration.seconds(playback.state.position).formatted(.time(pattern: .minuteSecond)))
          SetEntryVideoProgress(playback: playback, replay: true)
          Text(Duration.seconds(playback.state.duration).formatted(.time(pattern: .minuteSecond)))
        }
        .font(.system(.footnote, design: .monospaced, weight: .semibold))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
      }
      .background(
        LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
          .allowsHitTesting(false))
    }
    .onGeometryChange(for: CGSize.self) {
      $0.size
    } action: {
      size = $0
    }
    .onChange(of: phase) { _, phase in if phase != .active { playback.pause() } }
    .onDisappear { playback.pause() }
  }
}

private struct VideoReplayHeader: View {
  let playback: SetEntryVideoPlayer
  let saveButton: VideoBadgeSaveButton?
  let close: () -> Void
  @State private var speeds = false

  var body: some View {
    HStack(spacing: 10) {
      Button(action: close) {
        Image(systemName: "xmark").modifier(ReplayRoundButton())
      }
      .accessibilityLabel(String(localized: "student.completedVideo.close", bundle: .module))
      .accessibilityIdentifier("videoReplay.close")
      Text(StudentStrings.localized(.replayTitle))
        .shadow(color: .black.opacity(0.6), radius: 4)
      Spacer(minLength: 0)
      saveButton?.scaleEffect(44.0 / 36).frame(width: 44, height: 44)
      Button {
        speeds.toggle()
      } label: {
        Text(playback.state.speed.label)
          .font(.subheadline.weight(.semibold))
          .lineLimit(1).minimumScaleFactor(0.7)
          .modifier(ReplayRoundButton())
      }
      .accessibilityLabel(StudentStrings.localized(.setEntryVideoSpeed))
      .accessibilityValue(playback.state.speed.label)
      .popover(isPresented: $speeds, arrowEdge: .top) {
        VStack(spacing: 0) {
          ForEach(SetEntryVideoPlaybackState.Speed.allCases, id: \.self) { speed in
            let selected = playback.state.speed == speed
            Button {
              playback.setSpeed(speed)
              speeds = false
            } label: {
              Text(speed.label)
                .foregroundStyle(selected ? Color.MeetPR.goldRGB : .white)
                .frame(minWidth: 72, minHeight: 44)
                .background(.white.opacity(selected ? 0.08 : 0), in: .rect(cornerRadius: 10))
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
          }
        }
        .buttonStyle(.plain)
        .padding(6)
        .presentationCompactAdaptation(.popover)
      }
    }
    .font(.callout.weight(.semibold))
    .padding(14)
    .background(
      LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom)
        .ignoresSafeArea(edges: .top).allowsHitTesting(false))
  }
}

/// Same look as the save button, so the circles stay visible over black bars.
private struct ReplayRoundButton: ViewModifier {
  func body(content: Content) -> some View {
    content
      .frame(width: 44, height: 44)
      .background(.ultraThinMaterial, in: .circle)
      .overlay { Circle().stroke(.white.opacity(0.18), lineWidth: 1) }
  }
}

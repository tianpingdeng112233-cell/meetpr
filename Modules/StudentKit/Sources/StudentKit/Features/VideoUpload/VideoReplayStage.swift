import AVFoundation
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
  var speedReplay: BarSpeedReplay?
  var completedHeader: CompletedVideoPlayerHeader?
  var preview: BarSpeedRecord?
  var onMeasured: (() -> Void)?
  var albumSaved: Binding<Bool>?
  @State private var measured: (video: UUID, record: BarSpeedRecord)?
  @State private var measuring = false
  @State private var activeSource: BarSpeedSource?
  @State private var detail = false
  @State private var previewDetail = false
  @State private var failed = false
  @State private var size = CGSize.zero
  @State private var expanded = true
  @Environment(\.scenePhase) private var phase

  private var record: BarSpeedRecord? {
    if let measured, measured.video == speedReplay?.video { return measured.record }
    return preview ?? speedReplay?.record
  }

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
        if let record {
          BarSpeedOverlay(
            result: record.result, time: playback.state.position,
            aspect: playback.player?.currentItem?.presentationSize ?? .zero)
        }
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
    .ignoresSafeArea(edges: record == nil ? .top : [])
    .overlay(alignment: .top) {
      if preview != nil {
        HStack(spacing: 10) {
          SpeedIcon(symbol: "chevron.left", label: .back, action: close)
          Text(SpeedCopy.measure.text).font(.headline)
          Spacer()
          Button(SpeedCopy.done.text, action: close).buttonStyle(SpeedButton(kind: .primary))
        }.padding(14)
      } else if let completedHeader {
        completedHeader
      } else {
        VideoReplayHeader(saveButton: saveButton, close: close, measured: record != nil)
      }
    }
    .overlay(alignment: .bottom) {
      VStack(alignment: .leading, spacing: 16) {
        if let badge, badge.hasContent, errorMessage == nil {
          if let record {
            BarSpeedBadge(
              badge: badge, size: size, result: record.result, time: playback.state.position,
              expanded: $expanded
            )
            .padding(.bottom, 36)
          } else {
            VideoBadgeOverlay(info: badge, isExpanded: $expanded, size: size)
          }
        }
        HStack(spacing: preview == nil ? 12 : 8) {
          Text(Duration.seconds(playback.state.position).formatted(.time(pattern: .minuteSecond)))
            .fixedSize(horizontal: preview != nil, vertical: false)
          SetEntryVideoProgress(playback: playback, replay: true)
          Text(Duration.seconds(playback.state.duration).formatted(.time(pattern: .minuteSecond)))
            .fixedSize(horizontal: preview != nil, vertical: false)
          #if os(iOS)
            if let albumSaved, let badge,
              let asset = playback.player?.currentItem?.asset as? AVURLAsset
            {
              BarSpeedSaveButton(url: asset.url, badge: badge, saved: albumSaved)
            }
          #endif
        }
        .dynamicTypeSize(...(record == nil ? DynamicTypeSize.accessibility5 : .large))
        .font(.system(.footnote, design: .monospaced, weight: .semibold))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
      }
      .background(
        LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
          .allowsHitTesting(false))
    }
    #if MEETPR_VBT
      .overlay(alignment: .bottomTrailing) {
        if playback.player != nil, errorMessage == nil {
          if record != nil {
            SpeedDetailButton(
              filled: badge?.rpe != nil,
              ended: playback.state.duration > 0
                && playback.state.position >= playback.state.duration,
              action: {
                playback.pause()
                if preview == nil { detail = true } else { previewDetail = true }
              }
            )
            .dynamicTypeSize(...DynamicTypeSize.large)
            .padding(.horizontal, 14).padding(.bottom, 78)
          } else if speedReplay?.source != nil {
            SpeedEntry(measured: false) {
              playback.pause()
              guard let source = speedReplay?.source else { return }
              activeSource = source
              measuring = true
            }
            .dynamicTypeSize(...DynamicTypeSize.large)
            .padding(.horizontal, 14).padding(.bottom, 78)
          }
        }
      }
      .dynamicTypeSize(...(record == nil ? DynamicTypeSize.accessibility5 : .xxxLarge))
      .onChange(of: record?.id, initial: true) { _, id in playback.tracksBarSpeed = id != nil }
        #if os(iOS)
          .fullScreenCover(isPresented: $measuring) {
            if let speedReplay, let source = activeSource {
              BarSpeedSetup(
                source: source, cancel: { measuring = false },
                measured: { measurement in
                  Task {
                    do {
                      try await speedReplay.save(measurement)
                      measured = (speedReplay.video, measurement)
                      onMeasured?()
                      measuring = false
                      playback.seek(to: 0)
                      if !playback.state.isPlaying { playback.togglePlayback() }
                    } catch {
                      measuring = false
                      failed = true
                    }
                  }
                }
              )
              .presentationBackground(.clear)
            }
          }
          .alert(SpeedCopy.saveFailed.text, isPresented: $failed) {
            Button(SpeedCopy.okay.text) {}
          }
        #endif
        #if os(iOS)
          .fullScreenCover(isPresented: $detail) { SpeedPlaceholder { detail = false } }
        #else
          .sheet(isPresented: $detail) { SpeedPlaceholder { detail = false } }
        #endif
      .accessibilityHidden(previewDetail)
      .overlay {
        if previewDetail { SpeedPlaceholder { previewDetail = false } }
      }
    #endif
    .onGeometryChange(for: CGSize.self) {
      $0.size
    } action: {
      size = $0
    }
    .onChange(of: phase) { _, phase in if phase != .active { playback.pause() } }
    .onDisappear { playback.pause() }
  }
}

private struct SpeedPlaceholder: View {
  let back: () -> Void

  var body: some View {
    ZStack(alignment: .topLeading) {
      Color.black.ignoresSafeArea()
      Text(SpeedCopy.detail.text).font(.headline).frame(maxWidth: .infinity, minHeight: 44)
        .padding(14).foregroundStyle(.white)
      SpeedIcon(symbol: "chevron.left", label: .back, action: back).padding(14)
    }
  }
}

private struct VideoReplayHeader: View {
  let saveButton: VideoBadgeSaveButton?
  let close: () -> Void
  let measured: Bool

  var body: some View {
    HStack(spacing: 10) {
      Button(action: close) {
        Image(systemName: "xmark").modifier(ReplayRoundButton())
      }
      .accessibilityLabel(String(localized: "student.completedVideo.close", bundle: .module))
      .accessibilityIdentifier("videoReplay.close")
      Text(measured ? SpeedCopy.measure.text : StudentStrings.localized(.replayTitle))
        .shadow(color: .black.opacity(0.6), radius: 4)
      Spacer(minLength: 0)
      if measured {
        saveButton?.scaleEffect(44.0 / 36).padding(4)
      } else {
        saveButton?.scaleEffect(44.0 / 36).frame(width: 44, height: 44)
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

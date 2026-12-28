import AVFoundation
import DesignSystem
import SwiftUI

struct SelfVideoPage: View {
  let store: SelfTrainStore
  @State var playlist: SelfVideoPlaylist
  var retake: ((UUID) -> Void)?
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  #if os(iOS)
    @State private var audio = SelfVideoAudio()
    @State private var prompt = PermissionNoticePrompt()
  #endif

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Button {
          dismiss()
        } label: {
          Image(systemName: "xmark").dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(
            width: 44, height: 44
          )
          .background(.white.opacity(0.15), in: .circle)
        }.accessibilityLabel(selfText("history.close"))
        Text(playlist.current.title).font(.headline)
          .multilineTextAlignment(.center).frame(maxWidth: .infinity)
        Text(playlist.page ?? "").font(.subheadline.monospacedDigit())
          .foregroundStyle(.white.opacity(0.8)).frame(minWidth: 44)
      }.padding(.horizontal, 16).padding(.vertical, 8)
      SelfVideoStage(
        clip: playlist.current, seed: store.seedVideos[playlist.current.asset],
        retake: retake, step: step, previous: playlist.destination(-1),
        next: playlist.destination(1), authorize: authorize, began: began
      ).id(playlist.current.id)
    }
    .buttonStyle(.plain).foregroundStyle(.white)
    .background(Color.black.ignoresSafeArea())
    .preferredColorScheme(.dark)
    .accessibilityAction(.escape) { dismiss() }
    .transaction { if reduceMotion { $0.disablesAnimations = true } }
    #if os(iOS)
      .permissionNotices(prompt)
      .onDisappear { audio.end() }
    #endif
  }

  private func step(_ offset: Int) { playlist.step(offset) }

  /// Explains Photos access before the system asks. "Not now" goes back to where the student was.
  private func authorize() async -> Bool {
    #if os(iOS)
      guard store.seedVideos[playlist.current.asset] == nil else { return true }
      guard await PermissionNotice.playback.authorize(using: prompt) != nil else {
        dismiss()
        return false
      }
    #endif
    return true
  }

  // Leave other apps' music alone until there is something to play.
  private func began() {
    #if os(iOS)
      audio.begin()
    #endif
  }
}

private struct SelfVideoStage: View {
  let clip: SelfVideoPlaylist.Clip
  let seed: SelfTrainSeed.Video?
  let retake: ((UUID) -> Void)?
  let step: (Int) -> Void
  let previous: String?
  let next: String?
  let authorize: () async -> Bool
  let began: () -> Void
  @State private var playback = SetEntryVideoPlayer()
  @State private var failure: SelfVideoFailure?
  @State private var attempt = 0
  @State private var autoplay = true
  @Environment(\.scenePhase) private var phase

  var body: some View {
    VStack(spacing: 0) {
      ZStack {
        Color.black
        if let failure {
          SelfVideoMessage(failure: failure) { attempt += 1 }
            .padding(.horizontal, 64)
        } else if playback.player != nil {
          SetEntryVideoSurface(playback: playback, role: .expanded)
            .allowsHitTesting(false)
          if playback.state.duration == 0 { ProgressView().tint(.white) }
        } else {
          ProgressView().tint(.white)
        }
        HStack {
          if let previous { arrow(-1, label: previous) }
          Spacer()
          if let next { arrow(1, label: next) }
        }.padding(.horizontal, 14)
      }
      .contentShape(.rect)
      .simultaneousGesture(
        DragGesture(minimumDistance: 20).onEnded { value in
          let delta = value.translation
          guard abs(delta.width) >= 50, abs(delta.width) > abs(delta.height) else { return }
          step(delta.width < 0 ? 1 : -1)
        })
      SelfVideoBar(
        playback: playback, ready: failure == nil && playback.player != nil,
        retake: retake.map { action in { action(clip.id) } })
    }
    .task(id: attempt) {
      failure = nil
      playback.stop()
      autoplay = true
      guard await authorize(), !Task.isCancelled else { return }
      do {
        let item = try await SelfAlbum.playerItem(clip.asset, seed: seed)
        guard !Task.isCancelled else { return }
        playback.load(item: item)
        startIfActive()
      } catch {
        if !Task.isCancelled { failure = error as? SelfVideoFailure ?? .retry }
      }
    }
    .onChange(of: phase) { _, next in
      if next == .active {
        if failure == .needAccess { attempt += 1 } else { startIfActive() }
      } else {
        // A system prompt only interrupts playback. Leaving the app ends it.
        autoplay = next == .inactive && (autoplay || playback.state.isPlaying)
        playback.pause()
      }
    }
    // Covers autoplay and a manual start after the download finished in the background.
    .onChange(of: playback.state.isPlaying) { _, playing in if playing { began() } }
    .onChange(of: playback.hasError) { _, failed in if failed { failure = .retry } }
    .onReceive(
      NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification)
    ) {
      if let item = $0.object as? AVPlayerItem, item === playback.player?.currentItem {
        playback.pause()
        failure = .retry
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification))
    {
      if let item = $0.object as? AVPlayerItem, item === playback.player?.currentItem {
        playback.pause()
        playback.state.updateDuration(item.duration.seconds)
        playback.state.seek(to: playback.state.duration)
      }
    }
    .onDisappear { playback.stop() }
  }

  private func startIfActive() {
    guard autoplay, phase == .active, playback.player != nil else { return }
    autoplay = false
    playback.togglePlayback()
  }

  private func arrow(_ direction: Int, label: String) -> some View {
    Button {
      step(direction)
    } label: {
      Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(width: 46, height: 46)
        .background(.black.opacity(0.55), in: .circle)
        .overlay { Circle().stroke(.white.opacity(0.18)) }
    }
    .accessibilityLabel(label)
  }
}

private struct SelfVideoMessage: View {
  let failure: SelfVideoFailure
  let retry: () -> Void

  var body: some View {
    let message = SelfVideoNotice(failure: failure, retry: retry)
    ViewThatFits(in: .vertical) {
      message.fixedSize(horizontal: false, vertical: true)
      ScrollView { message }
    }
  }
}

private struct SelfVideoNotice: View {
  let failure: SelfVideoFailure
  let retry: () -> Void

  var body: some View {
    VStack(spacing: 12) {
      switch failure {
      case .gone:
        Image(systemName: "video.slash").font(.title)
        Text(selfText("video.gone"))
      case .needAccess:
        Text(selfText("video.needAccess"))
        #if os(iOS)
          Button(StudentStrings.localized(.coachPhotoSettings)) {
            if let url = URL(string: UIApplication.openSettingsURLString) {
              UIApplication.shared.open(url)
            }
          }.frame(minHeight: 44).foregroundStyle(Color.MeetPR.goldRGB)
        #endif
      case .retry:
        Button(StudentStrings.localized(.videoAttachmentSection002), action: retry)
          .frame(minHeight: 44).foregroundStyle(Color.MeetPR.goldRGB)
      }
    }.font(.headline).multilineTextAlignment(.center)
  }
}

private struct SelfVideoBar: View {
  let playback: SetEntryVideoPlayer
  let ready: Bool
  let retake: (() -> Void)?
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let layout =
      type.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 4))
      : AnyLayout(HStackLayout(spacing: 14))
    layout {
      if ready {
        HStack(spacing: 12) {
          SetEntryPlaybackToggle(playback: playback)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(width: 48, height: 48).background(.white.opacity(0.14), in: .circle)
          SetEntryVideoProgress(playback: playback, replay: true)
          Text(Duration.seconds(playback.state.position).formatted(.time(pattern: .minuteSecond)))
            .font(.footnote.monospacedDigit()).fixedSize()
        }
      } else {
        Spacer(minLength: 0).frame(height: 48)
      }
      if let retake {
        Button(action: retake) {
          Text(selfText("workout.retake")).font(.callout.bold())
            .padding(.horizontal, 16).frame(minHeight: 48)
            .background(.white.opacity(0.14), in: .capsule)
        }
      }
    }.padding(.horizontal, 18).padding(.vertical, 14)
  }
}

#if os(iOS)
  @MainActor private final class SelfVideoAudio {
    private let session = AVAudioSession.sharedInstance()
    private var restore: (() -> Void)?

    func begin() {
      guard restore == nil else { return }
      let category = session.category
      let mode = session.mode
      let options = session.categoryOptions
      restore = { [session] in
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(category, mode: mode, options: options)
      }
      try? session.setCategory(.playback, mode: .moviePlayback)
      try? session.setActive(true)
    }

    func end() {
      restore?()
      restore = nil
    }
  }
#endif

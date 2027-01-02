#if os(iOS)
  import AVFoundation
  import ChatUI
  import DesignSystem
  import SwiftUI
  import UIKit

  struct VideoTrimView: View {
    let session: VideoTrimSession
    let speedBadge: VideoBadgeInfo?
    @State private var measurement: BarSpeedRecord?
    @State private var measuring = false
    @State private var replaying = false
    @State private var savedToAlbum = Set<UUID>()
    let recordingBadge: VideoBadgeInfo?
    let albumPreference: Binding<Bool>?
    let uploadsOnSave: Bool

    @State private var player = AVPlayer()
    @State private var previewSeeker: VideoTrimPreviewSeeker?
    @State private var previewAudio: UploadVideoAudio?
    @State private var selection: VideoTrimSelection
    @State private var thumbnails = [CGImage?](repeating: nil, count: 10)
    @State private var isReady = false
    @State private var isPlaying = false
    @State private var isExporting = false
    @State private var playbackTask: Task<Void, Never>?
    @State private var exportTask: Task<Void, Never>?

    init(
      session: VideoTrimSession, uploadsOnSave: Bool = false, speedBadge: VideoBadgeInfo? = nil,
      recordingBadge: VideoBadgeInfo? = nil,
      albumPreference: Binding<Bool>? = nil
    ) {
      self.speedBadge = speedBadge
      self.recordingBadge = recordingBadge
      self.albumPreference = albumPreference
      self.uploadsOnSave = uploadsOnSave
      self.session = session
      _selection = State(
        initialValue: VideoTrimSelection(
          sourceDurationSeconds: 0,
          maxDurationSeconds: session.maxDurationSeconds
        )
      )
    }

    var body: some View {
      // The background ignores the safe area as a `.background` rather than a
      // ZStack sibling: inside a ZStack it would widen the stack's frame and
      // drag the toolbar up under the status bar with it (the #315 trap).
      VStack(spacing: 0) {
        VideoTrimToolbar(
          uploadsOnSave: uploadsOnSave,
          canSave: isReady && selection.isValid && !isExporting,
          canCancel: !isExporting,
          isExporting: isExporting,
          onCancel: cancel,
          onSave: save
        )
        VideoTrimTimeline(
          selection: selection,
          thumbnails: thumbnails,
          onMoveStart: moveStart,
          onMoveEnd: moveEnd,
          onFinish: { session.measure?.end($0, selection: selection) }
        )
        .padding(.horizontal, MeetPRSpacing.space4)
        .padding(.vertical, MeetPRSpacing.space3)
        .background(Color.MeetPR.surfaceCard)

        VideoTrimPlayerSurface(player: player)
          .overlay {
            if let recordingBadge, recordingBadge.hasContent {
              RecordingBadgePreview(url: session.sourceURL, badge: recordingBadge)
            }
            if isReady {
              Button(action: togglePlayback) {
                ZStack {
                  Color.clear
                  if !isPlaying {
                    Image(systemName: "play.fill").font(.title2)
                      .foregroundStyle(.white).frame(width: 60, height: 60)
                      .background(.black.opacity(0.55), in: .circle)
                  }
                }.contentShape(.rect)
              }
              .buttonStyle(.plain)
              .accessibilityLabel(
                StudentStrings.localized(
                  isPlaying ? .setEntryVideoPause : .setEntryVideoPlay)
              )
              .disabled(isExporting)
            } else {
              ProgressView(StudentStrings.localized(.videoTrimView001))
                .tint(.white)
                .foregroundStyle(.white)
            }
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(.black)
          #if MEETPR_VBT
            .overlay(alignment: .bottomTrailing) {
              if isReady, session.submission?.speedSet != nil, speedBadge != nil {
                SpeedEntry(measured: measurement != nil) {
                  pausePlayback()
                  if measurement == nil { measuring = true } else { replaying = true }
                }
                .disabled(isExporting)
                .padding(12)
              }
            }
          #endif

        if let albumPreference {
          Toggle(StudentStrings.localized(.cameraRecorderComponents006), isOn: albumPreference)
            .padding(.horizontal, MeetPRSpacing.space4)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color.MeetPR.bgBase.ignoresSafeArea())
      #if MEETPR_VBT
        .allowsHitTesting(!measuring && !replaying)
        .accessibilityHidden(measuring || replaying)
        .overlay {
          if let speedBadge {
            if measuring,
              let source = session.submission?.speedSource(
                original: session.sourceURL, selection: selection, badge: speedBadge)
            {
              BarSpeedSetup(
                source: source,
                cancel: { measuring = false },
                measured: {
                  measurement = $0
                  measuring = false
                  replaying = true
                })
            } else if replaying, let measurement {
              BarSpeedPreview(
                source: session.sourceURL, selection: selection, badge: speedBadge,
                record: measurement, saved: $savedToAlbum, close: { replaying = false })
            }
          }
        }
        .onChange(of: selection) { measurement = nil }
      #endif
      .modifier(TopSafeAreaFallback())
      .interactiveDismissDisabled(isExporting || measuring || replaying)
      .task(id: session.id) { await prepare() }
      .task(id: session.id, priority: .utility) { await session.preloadFrameRate() }
      .onDisappear {
        playbackTask?.cancel()
        // The export holds the source file; cancelling lets its cancellation
        // handler tear the session down instead of writing into a dead cover.
        exportTask?.cancel()
        player.pause()
        previewSeeker?.discardPending()
        previewSeeker = nil
        player.replaceCurrentItem(with: nil)
        previewAudio = nil
      }
    }
  }

  extension VideoTrimView {
    private func prepare() async {
      do {
        thumbnails = Array(repeating: nil, count: thumbnails.count)
        let asset = AVURLAsset(url: session.sourceURL)
        let duration = try await asset.load(.duration)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let mainTrack = try await AVAssetMainVideoTrack.select(from: videoTracks)
        // Every write below — terminal outcome, player item, ready flag — must
        // be gated on cancellation: `.task(id:)` tears down on disappear and a
        // late write would target a cover that is already gone.
        try Task.checkCancellation()
        guard duration.isNumeric, duration.seconds > 0, let mainTrack else {
          session.failed(stage: .trimInfo)
          return
        }
        selection = VideoTrimSelection(
          sourceDurationSeconds: duration.seconds,
          maxDurationSeconds: session.maxDurationSeconds
        )
        session.measure?.prepare(selection)
        let preview = try await AVAssetMainVideoTrack.previewAsset(
          source: asset, mainTrack: mainTrack, videoTrackCount: videoTracks.count)
        try Task.checkCancellation()
        let item = AVPlayerItem(asset: preview)
        player.replaceCurrentItem(with: item)
        previewSeeker = VideoTrimPreviewSeeker { seconds in
          await item.seek(
            to: CMTime(seconds: seconds, preferredTimescale: 600),
            toleranceBefore: .zero, toleranceAfter: .zero
          )
        }
        isReady = true
        await VideoTrimThumbnailGenerator().generate(
          asset: preview, durationSeconds: duration.seconds, count: thumbnails.count
        ) { index, image in
          guard !Task.isCancelled else { return }
          thumbnails[index] = image
        }
      } catch is CancellationError {
        // `.task(id:)` cancels on disappear; the cover's onDismiss owns the
        // outcome then. Reporting a failure here would turn a user cancel into
        // a spurious 「视频处理失败」.
      } catch {
        guard !Task.isCancelled else { return }
        session.failed(stage: .trimInfo, error: error)
      }
    }

    private func moveStart(_ seconds: Double) {
      pausePlayback()
      selection.moveStart(to: seconds)
      previewSeeker?.show(selection.startSeconds)
    }

    private func moveEnd(_ seconds: Double) {
      pausePlayback()
      selection.moveEnd(to: seconds)
      previewSeeker?.show(selection.endSeconds)
    }

    private func togglePlayback() {
      if isPlaying {
        pausePlayback()
        return
      }
      let pendingBoundary = previewSeeker?.target
      previewSeeker?.discardPending()
      let currentSeconds = pendingBoundary ?? player.currentTime().seconds
      guard let item = player.currentItem else { return }
      let restart =
        !currentSeconds.isFinite || currentSeconds < selection.startSeconds
        || currentSeconds >= selection.endSeconds - 0.03
      let destination = restart ? selection.startSeconds : pendingBoundary
      if previewAudio == nil { previewAudio = try? UploadVideoAudio(.preview) }
      guard previewAudio != nil else { return }
      isPlaying = true
      playbackTask?.cancel()
      playbackTask = Task { @MainActor in
        guard !Task.isCancelled else { return }
        if let destination {
          await item.seek(
            to: CMTime(seconds: destination, preferredTimescale: 600),
            toleranceBefore: .zero, toleranceAfter: .zero)
        }
        guard !Task.isCancelled else { return }
        player.play()
        while !Task.isCancelled, isPlaying {
          if player.currentTime().seconds >= selection.endSeconds - 0.03 {
            pausePlayback()
            seek(to: selection.startSeconds)
            return
          }
          try? await Task.sleep(for: .milliseconds(50))
        }
      }
    }

    private func pausePlayback() {
      playbackTask?.cancel()
      playbackTask = nil
      player.pause()
      isPlaying = false
    }

    private func seek(to seconds: Double) {
      player.seek(
        to: CMTime(seconds: seconds, preferredTimescale: 600),
        toleranceBefore: .zero,
        toleranceAfter: .zero
      )
    }

    private func cancel() {
      guard !isExporting else { return }
      pausePlayback()
      session.cancelled()
    }

    private func save() {
      guard isReady, selection.isValid, !isExporting else { return }
      pausePlayback()
      if uploadsOnSave { session.confirmUpload() }
      isExporting = true
      let selection = selection
      exportTask = Task { @MainActor in
        await session.exportTrim(selection: selection, measurement: measurement)
        isExporting = false
      }
    }
  }

  /// A cover presented from inside another cover can arrive with its safe-area
  /// insets already zeroed, which puts the toolbar under the clock and battery
  /// (the same symptom #315 fixed for the recorder). Measure what SwiftUI hands
  /// us and, only when it is empty, fall back to the window's real inset — the
  /// recorder path already gets a correct inset and must not be padded twice.
  private struct TopSafeAreaFallback: ViewModifier {
    @State private var providedTopInset: CGFloat?

    func body(content: Content) -> some View {
      content
        .safeAreaInset(edge: .top, spacing: 0) {
          Color.clear.frame(height: fallbackTopInset)
        }
        .overlay {
          GeometryReader { proxy in
            Color.clear
              .onAppear { providedTopInset = proxy.safeAreaInsets.top }
          }
          .allowsHitTesting(false)
        }
    }

    private var fallbackTopInset: CGFloat {
      guard let providedTopInset, providedTopInset < 1 else { return 0 }
      return Self.windowTopInset
    }

    private static var windowTopInset: CGFloat {
      UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .first { $0.activationState == .foregroundActive }?
        .keyWindow?
        .safeAreaInsets.top ?? 0
    }
  }

  private struct VideoTrimToolbar: View {
    let uploadsOnSave: Bool
    let canSave: Bool
    let canCancel: Bool
    let isExporting: Bool
    let onCancel: () -> Void
    let onSave: () -> Void

    var body: some View {
      HStack {
        Button(action: onCancel) {
          Image(systemName: "xmark")
            .font(.system(size: MeetPRFontMetrics.size17, weight: .semibold))
            .frame(width: MeetPRSpacing.minimumHitTarget, height: MeetPRSpacing.minimumHitTarget)
        }
        .disabled(!canCancel)
        Spacer()
        Text(StudentStrings.localized(.videoTrimView002))
          .font(.MeetPR.body(size: MeetPRFontMetrics.size17, weight: .semibold))
          .foregroundStyle(Color.MeetPR.textPrimary)
        Spacer()
        Button(action: onSave) {
          if isExporting {
            ProgressView()
              .tint(Color.MeetPR.gold500)
              .frame(width: MeetPRSpacing.minimumHitTarget, height: MeetPRSpacing.minimumHitTarget)
          } else {
            Text(StudentStrings.localized(uploadsOnSave ? .allDayUpload : .videoTrimView003))
              .font(.MeetPR.body(size: MeetPRFontMetrics.size16, weight: .semibold))
              .frame(
                minWidth: MeetPRSpacing.minimumHitTarget, minHeight: MeetPRSpacing.minimumHitTarget)
          }
        }
        .foregroundStyle(Color.MeetPR.gold500)
        .disabled(!canSave)
      }
      .padding(.horizontal, MeetPRSpacing.space2)
      .background(Color.MeetPR.surfaceCard)
    }
  }

  private struct VideoTrimPlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> VideoTrimPlayerUIView {
      let view = VideoTrimPlayerUIView()
      view.playerLayer.player = player
      return view
    }

    func updateUIView(_ uiView: VideoTrimPlayerUIView, context: Context) {
      uiView.playerLayer.player = player
    }
  }

  private final class VideoTrimPlayerUIView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
      guard let playerLayer = layer as? AVPlayerLayer else {
        preconditionFailure("VideoTrimPlayerUIView must use AVPlayerLayer")
      }
      playerLayer.videoGravity = .resizeAspect
      return playerLayer
    }
  }
#endif

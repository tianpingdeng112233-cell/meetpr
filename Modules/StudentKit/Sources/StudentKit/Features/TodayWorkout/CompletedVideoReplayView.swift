import ChatUI
import CoreModels
import DesignSystem
import SwiftUI

struct CompletedVideoReplayView: View {
  let model: CompletedVideoReplayModel
  let request: CompletedVideoReplayModel.Request
  @State private var playback = SetEntryVideoPlayer(preservesPlaybackIntentOnFailure: true)
  @State private var speedReplay: BarSpeedReplay?
  @State private var errorMessage: String?
  @State private var visit: FeedbackVisit?
  @State private var shownReview: UUID?
  @State private var showsReview = false
  @State private var automaticallyRetried = false
  @State private var isRefreshing = false
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    NavigationStack {
      Group {
        if request.duringTraining {
          // A server-only clip has no local upload record to edit.
          VStack(spacing: 0) {
            SetEntryVideoPlayerView(
              playback: playback, badge: request.badge, trainingReplay: true,
              speedReplay: speedReplay,
              replaySource: { _ in try await model.freshURL(for: request.video) },
              playbackMessage: errorMessage
                ?? (playback.hasError && automaticallyRetried && !isRefreshing
                  ? StudentStrings.localized(.videoAttachmentSection004) : nil),
              onClose: {
                var transaction = Transaction()
                transaction.disablesAnimations = reduceMotion
                withTransaction(transaction) { dismiss() }
              },
              retry: { Task { if errorMessage != nil { await load() } else { await retry() } } })
            VideoReplayBar(
              content: .init(
                state: .attached(cameraAvailable: false, canDelete: false, delivered: true),
                progress: nil, hasLocalVideo: false),
              canEdit: false, action: { _ in })
          }
          .buttonStyle(.plain)
          .foregroundStyle(.white)
          .preferredColorScheme(.dark)
        } else if let errorMessage {
          ContentUnavailableView {
            Label(errorMessage, systemImage: "exclamationmark.triangle")
          } actions: {
            Button(StudentStrings.localized(.videoAttachmentSection002)) {
              Task { await load() }
            }
            Button(StudentStrings.localized(.setEntryVideoCollapse)) { dismiss() }
          }
        } else {
          SetEntryVideoPlayerView(
            playback: playback, badge: request.badge, readOnly: true, speedReplay: speedReplay,
            showsPlaybackError: automaticallyRetried && !isRefreshing,
            onClose: { dismiss() },
            onReview: model.review(for: request.video) == nil
              ? nil
              : {
                if playback.state.isPlaying { playback.togglePlayback() }
                if let review = model.review(for: request.video) {
                  visit = FeedbackVisit(item: review, entry: "replay")
                  visit?.record("click", kind: "text")
                }
                showsReview = true
              },
            onReviewShown: {
              guard let review = model.review(for: request.video), shownReview != review.id,
                let shown = FeedbackVisit(item: review, entry: "replay")
              else { return }
              shownReview = review.id
              shown.record("shown", kind: "text")
            },
            retry: { Task { await retry() } })
        }
      }
      .background(.black)
      #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
      #endif
      .navigationDestination(isPresented: $showsReview) {
        if let review = model.review(for: request.video) {
          FeedbackDetailView(item: review, viewModel: model.feedback, entry: "replay", visit: visit)
            #if os(iOS)
              .toolbar(.visible, for: .navigationBar)
            #endif
        }
      }
    }
    .task { await load() }
    #if MEETPR_VBT
      .modifier(
        BarSpeedRefresh(replay: $speedReplay, key: request.id.uuidString) {
          await model.speedReplay(for: request.video)
        })
    #endif
    .onChange(of: playback.hasError) { _, failed in
      guard failed, !automaticallyRetried else { return }
      automaticallyRetried = true
      Task { await retry() }
    }
    .onDisappear { playback.stop() }
  }

  private func load() async {
    errorMessage = nil
    do {
      let source = try await model.source(for: request.video)
      try Task.checkCancellation()
      playback.load(attachmentID: request.id, source: source)
      if !playback.state.isExpanded { playback.state.toggleExpanded() }
      if !request.duringTraining { playback.togglePlayback() }
    } catch {
      guard !error.isTaskCancellation else { return }
      errorMessage = StudentStrings.localized(.videoAttachmentSection004)
    }
  }

  private func retry() async {
    isRefreshing = true
    defer { isRefreshing = false }
    await playback.retry { _ in try await model.freshURL(for: request.video) }
  }
}

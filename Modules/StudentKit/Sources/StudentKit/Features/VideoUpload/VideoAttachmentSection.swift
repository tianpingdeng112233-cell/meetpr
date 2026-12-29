import ChatUI
import CoreModels
import DesignSystem
import PhotosUI
import SwiftUI

/// Shared attachment lifecycle for the set editor and full-screen workout replay.
@available(iOS 17.0, macOS 14.0, *)
struct VideoAttachmentSection: View {
  @State private var submission: VideoSubmission
  let speedSet: BarSpeedSet?
  let draftID: UUID
  let slot: VideoAttachment.SetSlot?
  let studentID: UUID
  let trainingDate: Date
  let videoViewModel: VideoAttachmentViewModel
  @State private var speedReplay: BarSpeedReplay?
  @State private var albumSaveFailed = false
  let badge: VideoBadgeInfo?
  let playback: SetEntryVideoPlayer
  let initialSetLogID: UUID?
  let resolveSetLogID: @MainActor () async -> UUID?
  let onWillPick: (() -> Void)?

  let replay: VideoReplayContext?
  @State private var lastReplayRow: VideoAttachmentViewModel.RowState?
  @State private var confirmation: UUID?
  @State var busy = false
  @State private var replacingID: UUID?
  @State var automaticallyRetried = false
  @State var hasLocalVideo = false
  @State private var resolvedSetLogID: UUID?
  @State private var showingConsent = false
  @State private var showingPhotosPicker = false
  @State private var permissionPrompt = PermissionNoticePrompt()
  @State private var showingCamera = false
  @State private var pickedItem: PhotosPickerItem?
  @State private var libraryVideoToTrim: VideoTrimSession?
  @State private var activeLibraryTrimSession: VideoTrimSession?
  @State private var pendingSource: PendingSource?
  @State var playbackErrorMessage: String?
  @State var isLoadingPlayback = false
  @State var playbackLoadRevision = 0
  /// Covers the picker copy until the manager publishes its pending row.
  @State private var isPreparing = false
  @State private var importTask: Task<Void, Never>?

  private enum PendingSource { case camera, library }

  init(
    draftID: UUID, target: VideoSubmission.Target? = nil,
    slot: VideoAttachment.SetSlot? = nil,
    studentID: UUID,
    trainingDate: Date,
    videoViewModel: VideoAttachmentViewModel,
    badge: VideoBadgeInfo? = nil,
    playback: SetEntryVideoPlayer, speedSet: BarSpeedSet? = nil,
    initialSetLogID: UUID?,
    resolveSetLogID: @escaping @MainActor () async -> UUID?,
    onWillPick: (() -> Void)? = nil, replay: VideoReplayContext? = nil
  ) {
    _submission = State(
      initialValue: VideoSubmission(studentID: studentID, target: target, speedSet: speedSet))
    self.speedSet = speedSet
    self.draftID = draftID
    self.slot = slot
    self.studentID = studentID
    self.trainingDate = trainingDate
    self.videoViewModel = videoViewModel
    self.badge = badge
    self.playback = playback
    self.initialSetLogID = initialSetLogID
    self.resolveSetLogID = resolveSetLogID
    self.onWillPick = onWillPick
    self.replay = replay
    _resolvedSetLogID = State(initialValue: initialSetLogID)
  }

  var rowState: VideoAttachmentViewModel.RowState? {
    videoViewModel.replayRow(
      draftID: draftID, trainingDate: trainingDate, slot: slot,
      setID: resolvedSetLogID ?? initialSetLogID,
      attachmentID: lastReplayRow?.attachment.id ?? replay?.attachment.id)
  }

  var currentRecord: VideoAttachment? {
    rowState?.attachment ?? lastReplayRow?.attachment ?? replay?.attachment
  }

  var body: some View {
    let message = videoViewModel.processingFailureMessage(forDraftID: draftID)
    Group {
      if let replay {
        let row = rowState ?? lastReplayRow
        let record = row?.attachment ?? replay.attachment
        VideoReplayPanel(
          content: VideoReplayContent(
            state: presentationState, progress: row?.progress, hasLocalVideo: hasLocalVideo),
          attachmentID: record.id,
          canEdit: { replay.canEdit() && rowState?.attachment.id == record.id },
          busy: busy || isPreparing || videoViewModel.busyReplays.contains(record.id)
            || showingConsent || showingPhotosPicker,
          confirmation: $confirmation, pause: playback.pause,
          replace: {
            replacingID = record.id
            requestPick(.library)
          }, retry: retryAttachment, delete: { removeAttachment(confirmedReplayID: $0) },
          stage: {
            SetEntryVideoPlayerView(
              playback: playback, badge: badge, trainingReplay: true,
              speedReplay: speedReplay?.video == record.id ? speedReplay : nil,
              replaySource: { [videoViewModel] id in
                try await videoViewModel.playbackSource(attachmentID: id, trainingReplay: true)?.url
              },
              playbackMessage: playbackErrorMessage ?? playerFailure,
              onClose: replay.close, retry: retryPlayback)
          }
        )
        #if MEETPR_VBT
          .dynamicTypeSize(...(speedReplay == nil ? DynamicTypeSize.accessibility5 : .xxLarge))
        #endif
        .overlay(alignment: .bottom) {
          if let failure = deletionFailure(record.id) ?? message {
            Text(failure).font(.footnote).foregroundStyle(.white).padding()
              .background(.black.opacity(0.85), in: .rect(cornerRadius: 12))
              .padding(.bottom, 100).allowsHitTesting(false)
          }
        }
        .accessibilityAction(.escape) {
          if confirmation != nil { confirmation = nil } else { replay.close() }
        }
        .onChange(
          of: videoViewModel.deletedReplays.contains(
            lastReplayRow?.attachment.id ?? replay.attachment.id),
          initial: true
        ) { _, deleted in
          if deleted { replay.close() }
        }
        #if MEETPR_VBT
          .task(id: "\(record.id)-\(playbackLoadRevision)") {
            let result = await videoViewModel.manager.barSpeedReplay(record)
            if !Task.isCancelled { speedReplay = result }
          }
        #endif
        .onChange(of: rowState, initial: true) { _, newRow in
          if let newRow { lastReplayRow = newRow }
        }
        .task(id: record.status == .uploading ? record.remoteAttachmentID : nil) {
          if record.status == .uploading { await videoViewModel.observeTransfer(of: record) }
        }
        .onChange(of: playback.hasError) { _, failed in
          guard failed, !automaticallyRetried else { return }
          automaticallyRetried = true
          retryPlayback()
        }
      } else {
        InlineVideoAttachment(
          hasAttachment: rowState != nil, playback: playback, badge: badge,
          presentationState: presentationState, processingMessage: message,
          playbackErrorMessage: playbackErrorMessage, isLoadingPlayback: isLoadingPlayback,
          retryPlayback: retryPlayback, playAttachment: playAttachment,
          camera: { requestPick(.camera) }, library: { requestPick(.library) },
          removeAttachment: { removeAttachment() }, retryAttachment: retryAttachment)
      }
    }
    .alert(VideoPrivacyCopy.consentTitle, isPresented: $showingConsent) {
      Button(VideoPrivacyCopy.consentAgree) {
        videoViewModel.recordConsent()
        if let pendingSource {
          present(pendingSource)
        }
        pendingSource = nil
      }
      Button(VideoPrivacyCopy.consentDecline, role: .cancel) {
        pendingSource = nil
      }
    } message: {
      Text(VideoPrivacyCopy.consentBody)
    }
    .modifier(
      VideoMissingFileHost(
        model: videoViewModel, attachmentID: replay == nil ? nil : currentRecord?.id,
        canRestore: { id in
          guard let replay else { return true }
          return replay.canEdit() && rowState?.attachment.id == id
        },
        speedContext: { BarSpeedReplacement(video: $0, set: speedSet, badge: badge) },
        context: { _ in badge?.missingVideoLabel ?? "" },
        onRestored: {
          #if MEETPR_VBT
            speedReplay = nil
          #endif
          if replay != nil { reloadRestoredVideo() }
          if let record = rowState?.attachment, record.pendingDraftID != nil {
            await videoViewModel.retryPending(
              setLogID: record.setLogID, resolveSetLogID: { await ensureSetLogID() })
          }
        })
    )
    .photosPicker(
      isPresented: $showingPhotosPicker, selection: $pickedItem, matching: .videos,
      preferredItemEncoding: .current
    )
    .onChange(of: pickedItem) { _, newItem in
      guard let newItem else { return }
      pickedItem = nil
      if let replay {
        guard let replacingID, replay.canEdit(), rowState?.attachment.id == replacingID,
          videoViewModel.beginReplayAction(replacingID)
        else { return }
      }
      isPreparing = true
      importTask = Task { await importPicked(newItem) }
    }
    .onDisappear {
      importTask?.cancel()
      clearDeletionFailure()
    }
    .onChange(of: rowState?.attachment.status) { _, status in
      // Once the manager owns a row, its status drives the UI; drop the
      // local placeholder so error/cancel paths can restore the pick buttons.
      if status != nil, replay == nil { isPreparing = false }
    }
    .task(id: "\(currentRecord?.id.uuidString ?? "none")-\(playbackLoadRevision)") {
      await loadPlayback()
    }
    #if os(iOS)
      .alert(StudentStrings.localized(.cameraRecorderView013), isPresented: $albumSaveFailed) {
        Button(DesignSystemStrings.done) {}
      }
      .permissionNotices(permissionPrompt)
      .fullScreenCover(isPresented: $showingCamera) {
        CameraRecorderView(
          submission: submission,
          maxDurationSeconds: videoViewModel.maxDurationSeconds,
          isPresented: $showingCamera,
          onPicked: { url in
            isPreparing = true
            Task {
              await attach(sourceURL: url)
            }
          },
          onFailure: { error in
            videoViewModel.reportVideoProcessingFailure(draftID: draftID, error: error)
            isPreparing = false
          },
          badge: { badge },
          onAlbumSaveFailure: { albumSaveFailed = true },
          allDayFlow: true,
          startVisit: { CameraVisit(slot: slot, log: resolvedSetLogID ?? initialSetLogID) }
        )
      }
      .fullScreenCover(item: $libraryVideoToTrim, onDismiss: finishLibraryTrimPresentation) {
        VideoTrimView(session: $0, uploadsOnSave: true, speedBadge: badge)
      }
    #endif
  }
}

extension VideoAttachmentSection {
  private var presentationState: VideoAttachmentV3State {
    VideoAttachmentV3State.resolve(
      status: currentRecord.map {
        VideoDeliveryPresentation.hasFailure($0) ? .failed : $0.status
      },
      isPreparing: isPreparing,
      cameraAvailable: cameraAvailable
    )
  }

  private var cameraAvailable: Bool {
    #if os(iOS)
      CameraRecorderView.isAvailable
    #else
      false
    #endif
  }

  private func requestPick(_ source: PendingSource) {
    guard !isPreparing, activeLibraryTrimSession == nil, libraryVideoToTrim == nil else { return }
    clearDeletionFailure()
    onWillPick?()
    if videoViewModel.hasConsented {
      present(source)
    } else {
      pendingSource = source
      showingConsent = true
    }
  }

  private func present(_ source: PendingSource) {
    switch source {
    case .camera:
      #if os(iOS)
        Task {
          guard await PermissionNotice.record.authorize(using: permissionPrompt) != nil else {
            return
          }
          showingCamera = true
        }
      #endif
    case .library:
      showingPhotosPicker = true
    }
  }
  private func importPicked(_ item: PhotosPickerItem) async {
    defer { importTask = nil }
    let movie: PickedVideo?
    do {
      movie = try await PickedVideo.load(from: item)
    } catch {
      finishPreparation()
      guard !Task.isCancelled else { return }
      VideoProcessingDiagnostics().report(.picker, error: error)
      videoViewModel.reportVideoProcessingFailure(draftID: draftID, error: error)
      return
    }
    guard !Task.isCancelled else {
      if let movie { try? FileManager.default.removeItem(at: movie.url) }
      finishPreparation()
      return
    }
    guard let movie else {
      VideoProcessingDiagnostics().report(.picker, code: .noTransferable)
      videoViewModel.reportVideoProcessingFailure()
      finishPreparation()
      return
    }
    #if os(iOS)
      let session = VideoTrimSession(
        sourceURL: movie.url,
        maxDurationSeconds: videoViewModel.maxDurationSeconds, submission: submission,
        onSave: { editedURL in
          activeLibraryTrimSession = nil
          libraryVideoToTrim = nil
          Task { await attach(sourceURL: editedURL) }
        },
        onCancel: {
          activeLibraryTrimSession = nil
          libraryVideoToTrim = nil
          finishPreparation()
        },
        onFailure: {
          activeLibraryTrimSession = nil
          libraryVideoToTrim = nil
          videoViewModel.reportVideoProcessingFailure()
          finishPreparation()
        }
      )
      activeLibraryTrimSession = session
      libraryVideoToTrim = session
    #else
      await attach(sourceURL: movie.url)
    #endif
  }

  private func attach(sourceURL: URL) async {
    if let replay {
      guard replay.canEdit(), let replacingID, rowState?.attachment.id == replacingID else {
        try? FileManager.default.removeItem(at: sourceURL)
        finishPreparation()
        submission.consume()?.fail()
        return
      }
    }
    await videoViewModel.attach(
      sourceURL: sourceURL, draftID: draftID, studentID: studentID,
      trainingDate: trainingDate, slot: slot, receipt: submission.consume(), speed: submission,
      resolveSetLogID: { await ensureSetLogID() })
    finishPreparation()
    if videoViewModel.processingFailureMessage(forDraftID: draftID) == nil {
      #if os(iOS)
        _ = await PermissionNotice.upload.authorize(using: permissionPrompt)
      #endif
    }
  }

  private func finishLibraryTrimPresentation() {
    guard let session = activeLibraryTrimSession else {
      libraryVideoToTrim = nil
      return
    }
    session.cancelled()
  }

  private func finishPreparation() {
    if let replacingID { videoViewModel.endReplayAction(replacingID) }
    replacingID = nil
    isPreparing = false
  }

  func ensureSetLogID() async -> UUID? {
    if let resolvedSetLogID { return resolvedSetLogID }
    let resolved = await resolveSetLogID()
    resolvedSetLogID = resolved
    return resolved
  }
}

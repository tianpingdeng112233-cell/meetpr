import ChatUI
import CoreModels
import DesignSystem
import PhotosUI
import SwiftUI

/// Shared attachment lifecycle for the set editor and full-screen workout replay.
@available(iOS 17.0, macOS 14.0, *)
struct VideoAttachmentSection: View {
  @State private var submission: VideoSubmission
  let draftID: UUID
  let slot: VideoAttachment.SetSlot?
  let studentID: UUID
  let trainingDate: Date
  let videoViewModel: VideoAttachmentViewModel
  @State private var albumSaveFailed = false
  let badge: VideoBadgeInfo?
  let playback: SetEntryVideoPlayer
  let initialSetLogID: UUID?
  let resolveSetLogID: @MainActor () async -> UUID?
  let onWillPick: (() -> Void)?

  let replay: VideoReplayContext?
  @State private var lastReplayRow: VideoAttachmentViewModel.RowState?
  @State private var confirmation: UUID?
  @State private var busy = false
  @State var deleteFailure: String?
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

  private enum PendingSource {
    case camera
    case library
  }

  init(
    draftID: UUID, target: VideoSubmission.Target? = nil,
    slot: VideoAttachment.SetSlot? = nil,
    studentID: UUID,
    trainingDate: Date,
    videoViewModel: VideoAttachmentViewModel,
    badge: VideoBadgeInfo? = nil,
    playback: SetEntryVideoPlayer,
    initialSetLogID: UUID?,
    resolveSetLogID: @escaping @MainActor () async -> UUID?,
    onWillPick: (() -> Void)? = nil, replay: VideoReplayContext? = nil
  ) {
    _submission = State(initialValue: VideoSubmission(studentID: studentID, target: target))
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

  private var rowState: VideoAttachmentViewModel.RowState? {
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
          attachmentID: record.id, canEdit: replay.canEdit && rowState != nil,
          busy: isPreparing || busy || showingConsent || showingPhotosPicker,
          confirmation: $confirmation, pause: playback.pause,
          replace: { requestPick(.library) }, retry: retryAttachment, delete: removeAttachment,
          stage: {
            SetEntryVideoPlayerView(
              playback: playback, badge: badge, trainingReplay: true, replaySources: videoViewModel,
              playbackMessage: playbackErrorMessage ?? playerFailure,
              onClose: replay.close, retry: retryPlayback)
          }
        )
        .overlay(alignment: .bottom) {
          if let failure = deleteFailure ?? message {
            Text(failure).font(.footnote).foregroundStyle(.white).padding()
              .background(.black.opacity(0.85), in: .rect(cornerRadius: 12))
              .padding(.bottom, 100).allowsHitTesting(false)
          }
        }
        .accessibilityAction(.escape) {
          if confirmation != nil { confirmation = nil } else { replay.close() }
        }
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
          removeAttachment: removeAttachment, retryAttachment: retryAttachment)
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
        model: videoViewModel,
        context: { _ in
          [
            badge?.exerciseName,
            badge?.setOrdinal.map { HistoryEntriesView.setLabel(forZeroBasedIndex: $0 - 1) },
          ].compactMap { $0 }.joined(
            separator: " · ")
        },
        onRestored: {
          if replay != nil { playAttachment() }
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
      isPreparing = true
      importTask = Task { await importPicked(newItem) }
    }
    .onDisappear { importTask?.cancel() }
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
      .fullScreenCover(
        item: $libraryVideoToTrim,
        onDismiss: finishLibraryTrimPresentation
      ) { session in
        VideoTrimView(session: session, uploadsOnSave: true)
      }
    #endif
  }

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

}

// MARK: - Actions

extension VideoAttachmentSection {
  private func requestPick(_ source: PendingSource) {
    guard !isPreparing, activeLibraryTrimSession == nil, libraryVideoToTrim == nil else { return }
    deleteFailure = nil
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
      isPreparing = false
      guard !Task.isCancelled else { return }
      VideoProcessingDiagnostics().report(.picker, error: error)
      videoViewModel.reportVideoProcessingFailure(draftID: draftID, error: error)
      return
    }
    guard !Task.isCancelled else {
      if let movie { try? FileManager.default.removeItem(at: movie.url) }
      isPreparing = false
      return
    }
    guard let movie else {
      VideoProcessingDiagnostics().report(.picker, code: .noTransferable)
      videoViewModel.reportVideoProcessingFailure()
      isPreparing = false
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
          isPreparing = false
        },
        onFailure: {
          activeLibraryTrimSession = nil
          libraryVideoToTrim = nil
          videoViewModel.reportVideoProcessingFailure()
          isPreparing = false
        }
      )
      activeLibraryTrimSession = session
      libraryVideoToTrim = session
    #else
      await attach(sourceURL: movie.url)
    #endif
  }

  private func attach(sourceURL: URL) async {
    await videoViewModel.attach(
      sourceURL: sourceURL, draftID: draftID, studentID: studentID,
      trainingDate: trainingDate, slot: slot, receipt: submission.consume(),
      resolveSetLogID: { await ensureSetLogID() })
    isPreparing = false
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
    activeLibraryTrimSession = nil
    libraryVideoToTrim = nil
    isPreparing = false
  }

  private func ensureSetLogID() async -> UUID? {
    if let resolvedSetLogID { return resolvedSetLogID }
    let resolved = await resolveSetLogID()
    resolvedSetLogID = resolved
    return resolved
  }

  private func retryAttachment() {
    guard !busy, let record = rowState?.attachment else { return }
    busy = true
    deleteFailure = nil
    Task {
      defer { busy = false }
      if record.pendingDraftID != nil {
        await videoViewModel.retryPending(
          setLogID: record.setLogID, resolveSetLogID: { await ensureSetLogID() })
      } else {
        await videoViewModel.retry(setLogID: record.setLogID)
      }
    }
  }

  private func removeAttachment() {
    guard !busy, let record = rowState?.attachment else { return }
    busy = true
    deleteFailure = nil
    Task {
      defer { busy = false }
      guard videoViewModel.rowStates[record.setLogID]?.attachment.id == record.id,
        await videoViewModel.remove(setLogID: record.setLogID, fromReplay: replay != nil)
      else {
        deleteFailure = StudentStrings.localized(.accountSecurityViewModels002)
        return
      }
      replay?.close()
    }
  }

}

#if os(iOS)
  import ChatUI
  import DesignSystem
  import PhotosUI
  import SwiftUI
  import UIKit

  struct CameraRecorderView: View {
    let submission: VideoSubmission
    let maxDurationSeconds: TimeInterval
    @Binding var isPresented: Bool
    let onPicked: (URL) -> Void
    let onFailure: (Error?) -> Void
    let badge: () -> VideoBadgeInfo?
    let onAlbumSaveFailure: () -> Void
    let allDayFlow: Bool
    @State private var pickedAlbumVideo: PhotosPickerItem?
    @State private var albumImportTask: Task<Void, Never>?
    @State private var isImportingAlbumVideo = false
    @State private var albumImportFailureMessage: String?
    @State private var albumTrimFailed = false

    @Environment(\.scenePhase) private var scenePhase
    @State private var permissionPrompt = PermissionNoticePrompt()
    @State private var controller: RecorderSessionController
    @State private var trimPermissionPrompt = PermissionNoticePrompt()
    @AppStorage("videoRecorder.saveToPhotoLibrary") private var saveToPhotoLibrary = true
    @State private var toastMessage: String?
    @State private var isUsingRecording = false
    @State private var isApplyingTrim = false
    @State private var recordingToTrim: VideoTrimSession?
    @State private var activeRecordingTrimSession: VideoTrimSession?
    @State private var trimSuggestionState: RecorderTrimSuggestionState
    @State private var didRequestShutdown = false

    init(
      submission: VideoSubmission,
      maxDurationSeconds: TimeInterval,
      isPresented: Binding<Bool>,
      onPicked: @escaping (URL) -> Void,
      onFailure: @escaping (Error?) -> Void,
      badge: @escaping () -> VideoBadgeInfo?,
      onAlbumSaveFailure: @escaping () -> Void,
      allDayFlow: Bool = false,
      startVisit: @escaping () -> CameraVisit? = { CameraVisit(context: [:]) }
    ) {
      self.submission = submission
      self.maxDurationSeconds = maxDurationSeconds
      _isPresented = isPresented
      self.onPicked = onPicked
      self.onFailure = onFailure
      self.badge = badge
      self.onAlbumSaveFailure = onAlbumSaveFailure
      self.allDayFlow = allDayFlow
      _controller = State(
        initialValue: RecorderSessionController(
          maximumDuration: maxDurationSeconds, startVisit: startVisit))
      _trimSuggestionState = State(
        initialValue: RecorderTrimSuggestionState(
          isPermanentlyDisabled:
            RecorderTrimSuggestionPreference.isPermanentlyDisabled()
        )
      )
    }

    static var isAvailable: Bool {
      RecorderSessionWorker.isCameraAvailable
    }

    var body: some View {
      ZStack {
        Color.black.ignoresSafeArea()
        Group {
          switch controller.phase {
          case .preparing:
            ProgressView(StudentStrings.localized(.cameraRecorderView001))
              .tint(.white)
              .foregroundStyle(.white)
          case .ready, .switchingCamera, .starting, .recording, .stopping:
            RecorderCaptureView(
              controller: controller, showsAlbum: allDayFlow, albumSelection: $pickedAlbumVideo,
              onClose: close, onSwitchFailure: showToast,
              onRecordToggle: toggleRecording
            )
          case .review:
            if let url = controller.reviewURL {
              RecorderReviewView(
                url: url,
                badge: badge(),
                duration: controller.recordedDuration,
                saveToPhotoLibrary: saveToggleBinding(using: permissionPrompt),
                isBusy: isUsingRecording || isApplyingTrim,
                showsTrimSuggestion: trimSuggestionState.shouldShow,
                onRetake: { Task { await controller.retake() } },
                onTrim: { prepareTrim(of: url) },
                onNeverSuggestTrim: disableTrimSuggestion,
                onUse: { useRecording(url) },
                onClose: close
              )
              .task(id: url, priority: .utility) { await submission.preloadFrameRate(from: url) }
            }
          case .permissionDenied:
            RecorderStatusView(
              systemImage: "lock.trianglebadge.exclamationmark",
              title: StudentStrings.localized(.cameraRecorderView002),
              message: StudentStrings.localized(.cameraRecorderView003),
              primaryAction: .init(
                title: StudentStrings.localized(.cameraRecorderView004), systemImage: "gear",
                action: openSettings),
              secondaryAction: .init(
                title: StudentStrings.localized(.cameraRecorderView005), action: close)
            )
          case .unavailable:
            RecorderStatusView(
              systemImage: "video.slash",
              title: StudentStrings.localized(.cameraRecorderView006),
              message: StudentStrings.localized(.cameraRecorderView007),
              secondaryAction: .init(
                title: StudentStrings.localized(.cameraRecorderView005), action: close)
            )
          case .failed(let message):
            RecorderStatusView(
              systemImage: "exclamationmark.triangle",
              title: StudentStrings.localized(.cameraRecorderView008),
              message: message,
              primaryAction: .init(
                title: StudentStrings.localized(.cameraRecorderView009),
                systemImage: "arrow.clockwise",
                action: { Task { await controller.retry() } }
              ),
              secondaryAction: .init(
                title: StudentStrings.localized(.cameraRecorderView005),
                action: {
                  onFailure(nil)
                  close()
                }
              )
            )
          }
        }
        .disabled(isImportingAlbumVideo)
        .accessibilityHidden(isImportingAlbumVideo)

        if let toastMessage {
          RecorderToastView(message: toastMessage)
        }
        if isImportingAlbumVideo {
          RecorderAlbumImportView(onClose: close)
        }
      }
      .overlay(alignment: .bottomLeading) {
        if allDayFlow, controller.phase.showsFallbackAlbum {
          RecorderAlbumButton(selection: $pickedAlbumVideo)
            .disabled(isImportingAlbumVideo)
            .padding(.bottom, 32)
        }
      }
      .permissionNotices(permissionPrompt)
      .onChange(of: pickedAlbumVideo) { _, item in
        guard let item, !isImportingAlbumVideo else { return }
        pickedAlbumVideo = nil
        isImportingAlbumVideo = true
        albumImportTask = Task { await importAlbumVideo(item) }
      }
      .alert(
        albumImportFailureMessage ?? "",
        isPresented: Binding(
          get: { albumImportFailureMessage != nil },
          set: { if !$0 { albumImportFailureMessage = nil } })
      ) {
        Button(StudentStrings.localized(.cameraRecorderView005), role: .cancel) {}
      }
      .onChange(of: controller.phase) { _, phase in
        if allDayFlow, phase == .review, let url = controller.reviewURL,
          activeRecordingTrimSession == nil
        {
          prepareTrim(of: url)
        }
      }
      .fullScreenCover(
        item: $recordingToTrim,
        onDismiss: finishRecordingTrimPresentation
      ) { session in
        VideoTrimView(
          session: session, uploadsOnSave: allDayFlow,
          speedBadge: submission.speedSet == nil ? nil : badge(),
          recordingBadge: controller.phase == .review ? badge() : nil,
          albumPreference: controller.phase == .review && allDayFlow
            ? saveToggleBinding(using: trimPermissionPrompt) : nil
        )
        .permissionNotices(trimPermissionPrompt)
      }
      .task {
        UIApplication.shared.isIdleTimerDisabled = true
        if controller.phase == .preparing {
          await controller.prepare()
        }
      }
      .onDisappear {
        // Editor presentation hides the recorder; external dismissal shuts it down.
        guard activeRecordingTrimSession == nil || !isPresented else { return }
        shutdownRecorder()
      }
      .onChange(of: isPresented) { _, isPresented in
        if !isPresented { shutdownRecorder() }
      }
      .onChange(of: scenePhase) { _, newPhase in
        Task {
          switch newPhase {
          case .active:
            await controller.handleApplicationDidBecomeActive()
          case .background:
            await controller.handleApplicationDidEnterBackground()
          case .inactive:
            break
          @unknown default:
            break
          }
        }
      }
    }
  }

  extension CameraRecorderView {
    private func saveToggleBinding(using prompt: PermissionNoticePrompt) -> Binding<Bool> {
      Binding(
        get: { saveToPhotoLibrary },
        set: { newValue in
          if !newValue {
            saveToPhotoLibrary = false
            return
          }
          Task {
            guard let allowed = await PermissionNotice.album.authorize(using: prompt)
            else { return }
            if allowed {
              saveToPhotoLibrary = true
            } else {
              saveToPhotoLibrary = false
              showToast(StudentStrings.localized(.cameraRecorderView010))
            }
          }
        }
      )
    }

    private func toggleRecording() {
      guard !isImportingAlbumVideo else { return }
      Task {
        if controller.phase == .recording {
          await controller.stopRecording()
        } else {
          await controller.startRecording()
        }
      }
    }

    private func importAlbumVideo(_ item: PhotosPickerItem) async {
      defer {
        isImportingAlbumVideo = false
        albumImportTask = nil
      }
      do {
        let movie = try await PickedVideo.load(from: item)
        // Discard a provider's late copy after the recorder closes.
        guard isPresented, !Task.isCancelled else {
          if let movie { try? FileManager.default.removeItem(at: movie.url) }
          return
        }
        guard let movie else {
          VideoProcessingDiagnostics().report(.picker, code: .noTransferable)
          reportAlbumImportFailure()
          return
        }
        let session = VideoTrimSession(
          sourceURL: movie.url, maxDurationSeconds: maxDurationSeconds, submission: submission,
          onSave: { url in
            activeRecordingTrimSession = nil
            recordingToTrim = nil
            onPicked(url)
            isPresented = false
          },
          onCancel: { recordingToTrim = nil },
          onFailure: {
            albumTrimFailed = true
            recordingToTrim = nil
          })
        activeRecordingTrimSession = session
        recordingToTrim = session
      } catch {
        guard isPresented, !Task.isCancelled else { return }
        VideoProcessingDiagnostics().report(.picker, error: error)
        reportAlbumImportFailure(error)
      }
    }

    private func reportAlbumImportFailure(_ error: Error? = nil) {
      albumImportFailureMessage = VideoAttachmentViewModel.processingFailureMessage(for: error)
      onFailure(error)
    }

    private func prepareTrim(of sourceURL: URL) {
      guard recordingToTrim == nil, !isUsingRecording, !isApplyingTrim else { return }
      do {
        let workingURL = try RecorderVideoTrimFiles.makeWorkingCopy(of: sourceURL)
        let session = VideoTrimSession(
          sourceURL: workingURL,
          maxDurationSeconds: maxDurationSeconds, source: .camera, submission: submission,
          onSave: applyTrim,
          onCancel: { recordingToTrim = nil },
          onFailure: {
            recordingToTrim = nil
            showToast(StudentStrings.localized(.cameraRecorderView011))
          }
        )
        activeRecordingTrimSession = session
        recordingToTrim = session
      } catch {
        showToast(StudentStrings.localized(.cameraRecorderView012))
      }
    }

    private func applyTrim(_ editedURL: URL) {
      isApplyingTrim = true
      recordingToTrim = nil
      trimSuggestionState.completeTrim()
      Task {
        await controller.replaceReviewFile(with: editedURL)
        isApplyingTrim = false
        if allDayFlow, isPresented, controller.reviewURL == editedURL { useRecording(editedURL) }
      }
    }

    private func useRecording(_ url: URL) {
      guard isPresented, !isUsingRecording else { return }
      if allDayFlow { submission.confirm(sourceURL: url) }
      isUsingRecording = true
      Task {
        let accepted = await RecordingAlbumSave.authorizeAndUse(
          saveToAlbum: saveToPhotoLibrary,
          authorize: { await PermissionNotice.album.authorize(using: permissionPrompt) },
          isPresented: { isPresented },
          accept: { save in
            controller.relinquishReviewFile()
            RecordingAlbumSave.accept(
              url, badge: badge(), saveToAlbum: save,
              onPicked: onPicked, onFailure: onAlbumSaveFailure)
          },
          onDenied: onAlbumSaveFailure)
        if accepted { isPresented = false } else { submission.consume()?.fail() }
        isUsingRecording = false
      }
    }

    private func close() {
      controller.visit?.record("exit")
      isPresented = false
      shutdownRecorder()
    }

    private func disableTrimSuggestion() {
      trimSuggestionState.disablePermanently()
      RecorderTrimSuggestionPreference.disablePermanently()
    }

    private func finishRecordingTrimPresentation() {
      activeRecordingTrimSession?.cancelled()
      activeRecordingTrimSession = nil
      recordingToTrim = nil
      let shouldReportFailure = albumTrimFailed
      albumTrimFailed = false
      if !isPresented {
        shutdownRecorder()
      } else if shouldReportFailure {
        // Present only after the failed editor has fully dismissed.
        reportAlbumImportFailure()
      }
    }

    private func shutdownRecorder() {
      guard !didRequestShutdown else { return }
      didRequestShutdown = true
      albumImportTask?.cancel()
      albumImportTask = nil
      activeRecordingTrimSession?.cancelled()
      activeRecordingTrimSession = nil
      recordingToTrim = nil
      UIApplication.shared.isIdleTimerDisabled = false
      Task { await controller.close() }
    }

    private func showToast(_ message: String) {
      toastMessage = message
      Task {
        try? await Task.sleep(for: .seconds(2))
        if toastMessage == message { toastMessage = nil }
      }
    }
  }
#endif

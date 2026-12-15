#if os(iOS)
  import AVFoundation
  import Foundation
  import Observation

  enum CameraRecorderPhase: Equatable {
    case preparing
    case ready
    case switchingCamera
    case starting
    case recording
    case stopping
    case review
    case permissionDenied
    case unavailable
    case failed(String)

    var showsFallbackAlbum: Bool {
      switch self {
      case .preparing, .permissionDenied, .unavailable, .failed: true
      default: false
      }
    }
  }

  @MainActor
  @Observable
  final class RecorderSessionController {
    private(set) var phase: CameraRecorderPhase = .preparing
    private(set) var recordedDuration: TimeInterval = 0
    var reviewURL: URL? { reviewFileOwner.url }

    let maximumDuration: TimeInterval
    let captureSession: AVCaptureSession

    let startVisit: () -> CameraVisit?
    var visit: CameraVisit?
    private var usingFrontLens: Bool {
      captureSession.inputs.compactMap { $0 as? AVCaptureDeviceInput }
        .contains { $0.device.position == .front }
    }

    private let worker: RecorderSessionWorker
    private var machine = RecorderStateMachine()
    private var notificationTokens: [NSObjectProtocol] = []
    private var reviewFileOwner = RecorderReviewFileOwner()

    init(maximumDuration: TimeInterval, startVisit: @escaping () -> CameraVisit? = { nil }) {
      self.startVisit = startVisit
      self.maximumDuration = maximumDuration
      let worker = RecorderSessionWorker()
      self.worker = worker
      captureSession = worker.session
      observeInterruptions()
    }

    func prepare() async {
      guard machine.beginPreparation() else { return }
      visit = startVisit()
      visit?.prepare()
      phase = .preparing
      guard RecorderSessionWorker.isCameraAvailable else {
        machine.markUnavailable()
        visit?.record("failed")
        phase = .unavailable
        return
      }
      guard capturePermissionsGranted else {
        machine.denyPermission()
        visit?.record("permission")
        phase = .permissionDenied
        return
      }
      guard machine.state == .preparing else { return }

      do {
        try await worker.configureAndStart()
        guard machine.completePreparation() else {
          await worker.stopSession()
          return
        }
        visit?.ready(front: usingFrontLens)
        phase = .ready
      } catch {
        guard machine.state == .preparing else { return }
        machine.failPreparation()
        visit?.record("failed")
        phase = .failed(error.localizedDescription)
      }
    }

    func startRecording() async {
      guard let generation = machine.beginRecording() else { return }
      phase = .starting
      recordedDuration = 0
      let outputURL = FileManager.default.temporaryDirectory
        .appending(path: "meetpr-camera-\(UUID().uuidString).mp4")
      do {
        try await worker.startRecording(
          to: outputURL,
          maximumDuration: maximumDuration,
          onDuration: { [weak self] duration in
            Task { @MainActor in
              guard let self else { return }
              guard self.machine.state == .recording(generation: generation) else { return }
              self.recordedDuration = duration
            }
          },
          onAutomaticStop: { [weak self] in
            Task { @MainActor in
              await self?.stopRecording(expectedGeneration: generation)
            }
          },
          onFailure: { [weak self] message in
            Task { @MainActor in
              await self?.handleRecordingFailure(
                generation: generation,
                outputURL: outputURL,
                message: message
              )
            }
          }
        )
        guard machine.completeRecordingStart(generation: generation) else {
          await worker.cancelRecording()
          try? FileManager.default.removeItem(at: outputURL)
          return
        }
        visit?.record("start")
        phase = .recording
      } catch {
        try? FileManager.default.removeItem(at: outputURL)
        guard machine.failActiveOperation(generation: generation) else { return }
        visit?.record("failed")
        phase = .failed(error.localizedDescription)
      }
    }

    func stopRecording() async {
      await stopRecording(expectedGeneration: nil)
    }

    func retry() async {
      await prepare()
    }

    func relinquishReviewFile() {
      machine.close()
      _ = reviewFileOwner.relinquishReviewFile()
      // Dismissing the recorder calls close(), which stops the session.
    }

    func replaceReviewFile(with editedURL: URL) async {
      guard machine.state == .review else {
        try? FileManager.default.removeItem(at: editedURL)
        return
      }

      reviewFileOwner.replaceReviewFile(with: editedURL)
      recordedDuration = 0

      let duration = try? await AVURLAsset(url: editedURL).load(.duration)
      guard machine.state == .review, reviewURL == editedURL, let duration else { return }
      let seconds = duration.seconds
      if seconds.isFinite {
        recordedDuration = max(0, seconds)
      }
    }

    func close() async {
      machine.close()
      await worker.cancelRecording()
      reviewFileOwner.removeOwnedReviewFile()
      await worker.stopSession()
      removeInterruptionObservers()
    }

    func handleApplicationDidEnterBackground() async {
      if machine.activeGeneration != nil {
        await interruptRecording(message: StudentStrings.localized(.recorderSessionController001))
      } else if machine.state != .review {
        await worker.stopSession()
      }
    }

    func handleApplicationDidBecomeActive() async {
      guard machine.state != .closed else { return }
      if machine.state == .permissionDenied {
        guard capturePermissionsGranted else { return }
        await prepare()
        return
      }
      guard machine.state == .ready || machine.state == .switchingCamera else { return }
      guard capturePermissionsGranted else {
        machine.denyPermission()
        visit?.record("permission")
        phase = .permissionDenied
        await worker.stopSession()
        return
      }
      do {
        try await worker.configureAndStart()
      } catch {
        guard machine.state == .ready || machine.state == .switchingCamera else { return }
        _ = machine.beginPreparation()
        machine.failPreparation()
        visit?.record("failed")
        phase = .failed(error.localizedDescription)
      }
    }

    private func stopRecording(expectedGeneration: Int?) async {
      guard let generation = machine.beginStopping(expectedGeneration: expectedGeneration) else {
        return
      }
      phase = .stopping
      do {
        let url = try await worker.finishRecording()
        await worker.stopSession()
        guard machine.completeStop(generation: generation) else {
          try? FileManager.default.removeItem(at: url)
          return
        }
        recordedDuration = min(recordedDuration, maximumDuration)
        reviewFileOwner.takeOwnership(of: url)
        phase = .review
      } catch {
        await worker.cancelRecording()
        guard machine.failActiveOperation(generation: generation) else { return }
        visit?.record("failed")
        phase = .failed(error.localizedDescription)
      }
    }

    private var capturePermissionsGranted: Bool {
      AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    private func observeInterruptions() {
      let center = NotificationCenter.default
      notificationTokens.append(
        center.addObserver(
          forName: .AVCaptureSessionWasInterrupted,
          object: captureSession,
          queue: .main
        ) { [weak self] _ in
          Task { @MainActor in
            guard let self, self.machine.activeGeneration != nil else { return }
            await self.interruptRecording(
              message: StudentStrings.localized(.recorderSessionController001))
          }
        }
      )
      notificationTokens.append(
        center.addObserver(
          forName: .AVCaptureSessionRuntimeError,
          object: captureSession,
          queue: .main
        ) { [weak self] _ in
          Task { @MainActor in
            guard let self, self.machine.activeGeneration != nil else { return }
            await self.interruptRecording(
              message: StudentStrings.localized(.recorderSessionController002))
          }
        }
      )
    }

    private func removeInterruptionObservers() {
      for token in notificationTokens {
        NotificationCenter.default.removeObserver(token)
      }
      notificationTokens.removeAll()
    }

    private func interruptRecording(message: String) async {
      guard machine.interruptActiveOperation() else { return }
      visit?.record("interrupted")
      phase = .failed(message)
      await worker.cancelRecording()
      await worker.stopSession()
      recordedDuration = 0
      reviewFileOwner.removeOwnedReviewFile()
    }
  }

  extension RecorderSessionController {
    func switchCamera() async throws {
      guard machine.beginCameraSwitch() else { return }
      phase = .switchingCamera
      defer {
        if machine.completeCameraSwitch() { phase = .ready }
      }
      do {
        try await worker.switchCamera()
        if machine.state == .switchingCamera { visit?.flipped(front: usingFrontLens) }
      } catch is RecorderSessionWorker.CameraSwitchRecoveryFailure {
        guard machine.state == .switchingCamera else { return }
        _ = machine.beginPreparation()
        machine.failPreparation()
        visit?.record("flip_failed")
        phase = .failed(StudentStrings.localized(.cameraFlipFailed))
      } catch {
        visit?.record("flip_failed")
        throw error
      }
    }

    func retake() async {
      guard machine.state == .review else { return }
      reviewFileOwner.removeOwnedReviewFile()
      recordedDuration = 0
      await prepare()
    }

    fileprivate func handleRecordingFailure(
      generation: Int,
      outputURL: URL,
      message: String
    ) async {
      guard machine.failActiveOperation(generation: generation) else { return }
      visit?.record("failed")
      phase = .failed(message)
      recordedDuration = 0
      reviewFileOwner.removeOwnedReviewFile()
      await worker.cancelRecording()
      try? FileManager.default.removeItem(at: outputURL)
    }
  }
#endif

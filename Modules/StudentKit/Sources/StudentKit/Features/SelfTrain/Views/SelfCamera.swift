import Foundation
import Photos

import os

#if os(iOS)
  import ChatUI
  import DesignSystem
  import PhotosUI
  import SwiftUI
  import UIKit
#endif

@MainActor enum SelfAlbum {
  /// The recorder owns the source. Only a successfully rendered badge may reach Photos.
  static func save(
    export: () async throws -> URL,
    write: (URL) async -> String? = writeVideo
  ) async -> String? {
    guard let file = try? await export() else { return nil }
    defer { try? FileManager.default.removeItem(at: file) }
    return await write(file)
  }

  private nonisolated static func writeVideo(_ file: URL) async -> String? {
    let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
    guard status == .authorized || status == .limited else { return nil }
    // Photos supplies the placeholder inside the change block, before commit can fail.
    let identifier = OSAllocatedUnfairLock<String?>(initialState: nil)
    do {
      try await PHPhotoLibrary.shared().performChanges {
        let request = PHAssetCreationRequest.forAsset()
        request.addResource(with: .video, fileURL: file, options: nil)
        let localIdentifier = request.placeholderForCreatedAsset?.localIdentifier
        identifier.withLock { $0 = localIdentifier }
      }
      return identifier.withLock { $0 }
    } catch {
      return nil
    }
  }
}

#if os(iOS)
  struct SelfCamera: View {
    let capture: SelfCapture
    let onSaved: (String) async -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var controller = RecorderSessionController(
      maximumDuration: VideoUploadConfiguration.default.maxDurationSeconds)
    @State private var prompt = PermissionNoticePrompt()
    @State private var saving = false
    @State private var failure: String?
    @State private var denied = false

    var body: some View {
      ZStack {
        Color.black.ignoresSafeArea()
        switch controller.phase {
        case .preparing:
          ProgressView(StudentStrings.localized(.cameraRecorderView001))
        case .ready, .switchingCamera, .starting, .recording, .stopping:
          RecorderCaptureView(
            controller: controller, showsAlbum: false, albumSelection: .constant(nil),
            onClose: { dismiss() }, onSwitchFailure: { failure = $0 },
            onRecordToggle: {
              Task {
                if controller.phase == .recording {
                  await controller.stopRecording()
                } else {
                  await controller.startRecording()
                }
              }
            })
        case .review:
          if let url = controller.reviewURL { review(url) }
        case .permissionDenied:
          RecorderStatusView(
            systemImage: "lock.trianglebadge.exclamationmark",
            title: StudentStrings.localized(.cameraRecorderView002),
            message: StudentStrings.localized(.cameraRecorderView003),
            primaryAction: .init(
              title: StudentStrings.localized(.cameraRecorderView004), systemImage: "gear",
              action: openSettings),
            secondaryAction: .init(
              title: StudentStrings.localized(.cameraRecorderView005), action: { dismiss() }))
        case .unavailable:
          RecorderStatusView(
            systemImage: "video.slash", title: StudentStrings.localized(.cameraRecorderView006),
            message: StudentStrings.localized(.cameraRecorderView007),
            secondaryAction: .init(
              title: StudentStrings.localized(.cameraRecorderView005), action: { dismiss() }))
        case .failed(let message):
          RecorderStatusView(
            systemImage: "exclamationmark.triangle",
            title: StudentStrings.localized(.cameraRecorderView008), message: message,
            primaryAction: .init(
              title: StudentStrings.localized(.cameraRecorderView009),
              systemImage: "arrow.clockwise",
              action: { Task { await controller.retry() } }),
            secondaryAction: .init(
              title: StudentStrings.localized(.cameraRecorderView005), action: { dismiss() }))
        }
      }
      .foregroundStyle(.white)
      .permissionNotices(prompt)
      .alert(
        failure ?? "",
        isPresented: Binding(
          get: { failure != nil }, set: { if !$0 { failure = nil } })
      ) {
        if denied { Button(StudentStrings.localized(.cameraRecorderView004), action: openSettings) }
        Button(selfText("workout.cancel"), role: .cancel) {}
      }
      .task {
        guard await PermissionNotice.selfRecord.authorize(using: prompt) != nil else {
          dismiss()
          return
        }
        await controller.prepare()
      }
      .onChange(of: phase) { _, value in
        Task {
          if value == .background { await controller.handleApplicationDidEnterBackground() }
          if value == .active { await controller.handleApplicationDidBecomeActive() }
        }
      }
      .onDisappear { Task { await controller.close() } }
    }

    private func review(_ url: URL) -> some View {
      VStack(spacing: 0) {
        LoopingVideoPlayer(url: url)
          .overlay { RecordingBadgePreview(url: url, badge: capture.badge) }
          .overlay(alignment: .topLeading) {
            Button {
              dismiss()
            } label: {
              Image(systemName: "xmark").frame(width: 52, height: 52)
            }.accessibilityLabel(selfText("workout.cancel"))
          }
        HStack(spacing: 14) {
          Button {
            Task { await controller.retake() }
          } label: {
            Text(selfText("workout.retake")).frame(maxWidth: .infinity, minHeight: 56).selfAction()
          }
          Button {
            Task { await save(url) }
          } label: {
            Text(selfText("workout.saveVideo")).frame(maxWidth: .infinity, minHeight: 56)
              .selfAction()
          }
        }.font(.headline).padding(20)
      }.disabled(saving).overlay { if saving { ProgressView().tint(.white) } }
    }

    private func save(_ url: URL) async {
      guard !saving else { return }
      saving = true
      defer { saving = false }
      guard let allowed = await PermissionNotice.album.authorize(using: prompt) else { return }
      denied = !allowed
      if allowed,
        let identifier = await SelfAlbum.save(
          export: { try await VideoBadgeExporter().export(sourceURL: url, badge: capture.badge) })
      {
        await onSaved(identifier)
        dismiss()
      } else {
        failure = StudentStrings.localized(.cameraRecorderView013)
      }
    }

    private func openSettings() {
      if let url = URL(string: UIApplication.openSettingsURLString) {
        UIApplication.shared.open(url)
      }
    }
  }
#endif

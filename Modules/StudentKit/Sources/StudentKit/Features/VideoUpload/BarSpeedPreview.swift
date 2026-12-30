import ChatUI
import Foundation

/// Once authorized, an album save outlives the preview. Its input is a link
/// to the preview trim, never the editor's source or the upload trim.
@MainActor
enum BarSpeedAlbumExport {
  static func start(
    source: URL, badge: VideoBadgeInfo,
    save: @escaping @MainActor (URL) async -> Bool
  ) throws -> Task<Bool, Error> {
    let input = URL.temporaryDirectory
      .appending(path: "meetpr-vbt-\(UUID()).\(source.pathExtension)")
    try FileManager.default.linkItem(at: source, to: input)
    return Task {
      defer { try? FileManager.default.removeItem(at: input) }
      let output = try await VideoBadgeExporter().export(sourceURL: input, badge: badge.speedBadge)
      defer { try? FileManager.default.removeItem(at: output) }
      return await save(output)
    }
  }
}

#if os(iOS)
  import AVFoundation
  import DesignSystem
  import SwiftUI

  /// Preview the selected interval on a zero-based time line, just like uploaded playback.
  struct BarSpeedPreview: View {
    let source: URL
    let selection: VideoTrimSelection
    let badge: VideoBadgeInfo
    let record: BarSpeedRecord
    @Binding var saved: Set<UUID>
    let close: () -> Void
    @State private var playback = SetEntryVideoPlayer()
    @State private var clip: URL?
    @State private var failed = false
    @State private var audio: UploadVideoAudio?

    var body: some View {
      VideoReplayStage(
        playback: playback, badge: badge, saveButton: nil, errorMessage: nil, close: close,
        retry: {}, preview: record,
        albumSaved: Binding(
          get: { saved.contains(record.id) },
          set: { if $0 { saved.insert(record.id) } })
      )
      .foregroundStyle(.white)
      .background(Color.black.ignoresSafeArea())
      .buttonStyle(.plain)
      .task {
        do {
          let url = try await PassthroughVideoTrimExporter().export(
            sourceURL: source, selection: selection)
          guard !Task.isCancelled else {
            try? FileManager.default.removeItem(at: url)
            return
          }
          clip = url
          audio = try? UploadVideoAudio(.preview)
          playback.load(item: AVPlayerItem(url: url))
          playback.togglePlayback()
        } catch is CancellationError {
          return
        } catch { failed = !Task.isCancelled }
      }
      .onDisappear {
        playback.stop()
        if let clip { try? FileManager.default.removeItem(at: clip) }
      }
      .alert(SpeedCopy.failed.text, isPresented: $failed) {
        Button(SpeedCopy.back.text, action: close)
      }
    }
  }

  struct BarSpeedSaveButton: View {
    let url: URL
    let badge: VideoBadgeInfo
    @Binding var saved: Bool
    @State private var saving = false
    @State private var failed = false
    @State private var prompt = PermissionNoticePrompt()

    var body: some View {
      BarSpeedSaveControl(saved: $saved, saving: $saving)
        .permissionNotices(prompt)
        .task(id: saving) {
          guard saving else { return }
          defer { saving = false }
          guard let allowed = await PermissionNotice.album.authorize(using: prompt) else { return }
          guard allowed else {
            failed = true
            return
          }
          do {
            let export = try BarSpeedAlbumExport.start(source: url, badge: badge) {
              await VideoLibrarySaver.save($0)
            }
            saved = try await export.value
            failed = !saved
          } catch { failed = !Task.isCancelled }
        }
        .alert(SpeedCopy.albumFailed.text, isPresented: $failed) {
          Button(SpeedCopy.okay.text) {}
        }
    }
  }
#endif

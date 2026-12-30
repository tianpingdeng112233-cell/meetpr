import ChatUI
import CoreModels
import DesignSystem
import PhotosUI
import SwiftUI

struct VideoMissingFileHost: ViewModifier {
  let model: VideoAttachmentViewModel
  var enabled = true
  var attachmentID: UUID?
  var canRestore: @MainActor (UUID) -> Bool = { _ in true }
  var speedContext: @MainActor (VideoAttachment) -> BarSpeedReplacement? = { _ in nil }
  let context: (VideoAttachment) -> String
  var onDismiss: () -> Void = {}
  var onRestored: () async -> Void = {}

  @MainActor var presented: Binding<VideoAttachment?> {
    Binding(
      get: {
        guard enabled, let record = model.missingAttachment,
          attachmentID == nil || record.id == attachmentID
        else { return nil }
        return record
      },
      set: { value in
        if value == nil, enabled, attachmentID == nil || model.missingAttachment?.id == attachmentID
        {
          model.missingAttachment = nil
        }
      })
  }

  @MainActor func restore(_ record: VideoAttachment, from url: URL, speed: VideoSubmission? = nil)
    async
  {
    guard presented.wrappedValue?.id == record.id, canRestore(record.id),
      attachmentID == nil || model.beginReplayAction(record.id)
    else {
      try? FileManager.default.removeItem(at: url)
      return
    }
    defer { if let attachmentID { model.endReplayAction(attachmentID) } }
    if await model.restoreMissingVideo(record, sourceURL: url, speed: speed), canRestore(record.id)
    {
      await onRestored()
    }
  }

  func body(content: Content) -> some View {
    content.sheet(
      item: presented,
      onDismiss: onDismiss
    ) { record in
      VideoMissingFileSheet(
        record: record, context: context(record), model: model,
        speed: BarSpeedAccess.enabled ? speedContext(record) : nil,
        onRestore: { await restore(record, from: $0, speed: $1) })
    }
  }
}

private struct VideoMissingFileSheet: View {
  let record: VideoAttachment
  let context: String
  let model: VideoAttachmentViewModel
  let speed: BarSpeedReplacement?
  let onRestore: (URL, VideoSubmission?) async -> Void
  @State private var item: PhotosPickerItem?
  @State private var isImporting = false
  @State private var importTask: Task<Void, Never>?
  @State private var trim: VideoTrimSession?

  var body: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.space4) {
      Text(context).font(.footnote).foregroundStyle(Color.MeetPR.textSecondary)
      Label(
        StudentStrings.localized(.videoMissingTitle), systemImage: "exclamationmark.triangle.fill"
      )
      .font(.title3.bold()).foregroundStyle(Color.MeetPR.danger)
      Text(StudentStrings.localized(.videoMissingBody))
        .font(.body).fixedSize(horizontal: false, vertical: true)
      PhotosPicker(selection: $item, matching: .videos, preferredItemEncoding: .current) {
        Text(StudentStrings.localized(.videoPickAgain))
          .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.minimumHitTarget)
      }
      .buttonStyle(.borderedProminent).tint(Color.MeetPR.goldCTA)
      .disabled(isImporting)
      if let error = model.lastErrorMessage {
        Text(error).font(.footnote).foregroundStyle(Color.MeetPR.danger)
      }
      Button(StudentStrings.localized(.videoLeaveForNow)) {
        if model.missingAttachment?.id == record.id { model.missingAttachment = nil }
      }
      .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.minimumHitTarget)
    }
    .padding(MeetPRSpacing.space5)
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
    .onChange(of: item) { _, selected in
      guard let selected else { return }
      item = nil
      isImporting = true
      importTask = Task { await importVideo(selected) }
    }
    .onDisappear { importTask?.cancel() }
    #if os(iOS)
      .fullScreenCover(item: $trim) { session in
        VideoTrimView(session: session, uploadsOnSave: true, speedBadge: speed?.badge)
      }
    #endif
  }

  private func importVideo(_ item: PhotosPickerItem) async {
    defer { importTask = nil }
    do {
      let movie = try await PickedVideo.load(from: item)
      guard !Task.isCancelled, model.missingAttachment?.id == record.id else {
        if let movie { try? FileManager.default.removeItem(at: movie.url) }
        isImporting = false
        return
      }
      guard let movie else {
        VideoProcessingDiagnostics().report(.picker, code: .noTransferable)
        isImporting = false
        return
      }
      #if os(iOS)
        trim = VideoTrimSession(
          sourceURL: movie.url, maxDurationSeconds: model.maxDurationSeconds,
          submission: speed?.submission,
          onSave: { url in
            trim = nil
            Task { await restore(url) }
          },
          onCancel: {
            trim = nil
            isImporting = false
          },
          onFailure: {
            trim = nil
            isImporting = false
            model.reportVideoProcessingFailure()
          })
      #else
        await restore(movie.url)
      #endif
    } catch {
      isImporting = false
      guard !Task.isCancelled, model.missingAttachment?.id == record.id else { return }
      VideoProcessingDiagnostics().report(.picker, error: error)
      model.reportVideoProcessingFailure(draftID: record.pendingDraftID, error: error)
    }
  }

  private func restore(_ url: URL) async {
    await onRestore(url, speed?.submission)
    isImporting = false
  }
}

extension VideoBadgeInfo {
  @MainActor var missingVideoLabel: String {
    [
      exerciseName,
      setOrdinal.map { HistoryEntriesView.setLabel(forZeroBasedIndex: $0 - 1) },
    ].compactMap { $0 }.joined(separator: " · ")
  }
}

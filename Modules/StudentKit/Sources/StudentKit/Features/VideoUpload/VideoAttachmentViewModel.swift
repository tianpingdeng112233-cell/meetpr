import CoreModels
import Foundation
import Observation

/// UI-facing state for set-video attachments, keyed by set-log id. Owned by
/// TodayWorkoutView; SetEntrySheet renders per-set state from `rowStates`.
@MainActor
@Observable
public final class VideoAttachmentViewModel {
  public struct RowState: Equatable, Sendable {
    public var attachment: VideoAttachment
    /// 0...1 across part uploads; meaningful while `status == .uploading`.
    public var progress: Double
  }

  public static let consentDefaultsKey = "video_upload_consent_v1"

  let maxDurationSeconds: Double
  private(set) var hasLoadedAttachments = false
  public private(set) var rowStates: [UUID: RowState] = [:]
  public private(set) var lastErrorMessage: String?
  /// The set draft a processing failure belongs to; nil means it is not tied to one set.
  private(set) var lastErrorDraftID: UUID?
  public private(set) var retryErrorMessage: String?
  var missingAttachment: VideoAttachment?
  private(set) var busyReplays: Set<UUID> = []
  private(set) var deletedReplays: Set<UUID> = []
  /// Shared like the busy state: the page that asked for a deletion may already be closed.
  private(set) var failedReplayDeletions: Set<UUID> = []

  func beginReplayAction(_ id: UUID) -> Bool {
    guard !deletedReplays.contains(id), busyReplays.insert(id).inserted else { return false }
    failedReplayDeletions.remove(id)
    return true
  }

  func clearReplayFailure(_ id: UUID) {
    failedReplayDeletions.remove(id)
  }

  func endReplayAction(_ id: UUID) {
    busyReplays.remove(id)
  }

  weak var workoutForRetries: TodayWorkoutViewModel?
  var speedSaveFailed = false
  let manager: VideoUploadManager
  private let consentDefaults: UserDefaults
  // nonisolated(unsafe) + ObservationIgnored: written only on the main actor;
  // deinit (nonisolated) just cancels it.
  @ObservationIgnored nonisolated(unsafe) private var observeTask: Task<Void, Never>?

  public init(manager: VideoUploadManager, consentDefaults: UserDefaults = .standard) {
    self.manager = manager
    self.consentDefaults = consentDefaults
    self.maxDurationSeconds = manager.configuration.maxDurationSeconds
  }

  public func reportVideoProcessingFailure() {
    reportVideoProcessingFailure(draftID: nil)
  }

  static func processingFailureMessage(for error: Error?) -> String {
    StudentStrings.localized(
      error is AlbumVideoImportError ? .incompleteAlbumVideo : .videoAttachmentViewModel001)
  }

  func reportVideoProcessingFailure(draftID: UUID?, error: Error? = nil) {
    lastErrorMessage = Self.processingFailureMessage(for: error)
    lastErrorDraftID = draftID
  }

  /// A set's entry sheet shows only its own failure, or one not tied to any set.
  func processingFailureMessage(forDraftID draftID: UUID?) -> String? {
    guard let lastErrorMessage else { return nil }
    guard let owner = lastErrorDraftID else { return lastErrorMessage }
    return owner == draftID ? lastErrorMessage : nil
  }

  func clearProcessingFailure() {
    lastErrorMessage = nil
    lastErrorDraftID = nil
    retryErrorMessage = nil
  }

  deinit {
    observeTask?.cancel()
  }

  // MARK: - Consent (local-only in V0.1; see spec 027 Implementation Notes)

  public var hasConsented: Bool {
    consentDefaults.bool(forKey: Self.consentDefaultsKey)
  }

  public func recordConsent() {
    consentDefaults.set(true, forKey: Self.consentDefaultsKey)
  }

  // MARK: - Lifecycle

  /// Reconnects interrupted background work, loads existing attachments, and
  /// starts observing manager events. Idempotent.
  public func start(studentID: UUID) async {
    guard observeTask == nil else { return }
    observeTask = Task { [weak self] in
      guard let stream = await self?.manager.events() else { return }
      for await event in stream {
        self?.apply(event)
      }
    }

    await manager.recoverInterruptedUploads(studentID: studentID)
    guard let attachments = try? await manager.repository.fetchAll(studentID: studentID) else {
      return
    }
    for attachment in attachments.sorted(by: { $0.recordedAt < $1.recordedAt }) {
      rowStates[attachment.setLogID] = RowState(
        attachment: attachment,
        progress: attachment.uploadFraction(partSize: manager.configuration.partSizeBytes)
      )
    }
    hasLoadedAttachments = true
  }

  /// Sample only while this camera is visible and its upload is in flight.
  func observeTransfer(of attachment: VideoAttachment) async {
    guard let reporter = manager.service as? any VideoUploadByteReporting else { return }
    let key = attachment.setLogID
    while !Task.isCancelled, let current = rowStates[key]?.attachment,
      current.id == attachment.id, current.status == .uploading,
      let generation = current.uploadGeneration
    {
      let bytes = await reporter.sentBytesByPart(recordID: current.id, generation: generation)
      if !Task.isCancelled, let latest = rowStates[key],
        latest.attachment.id == current.id, latest.attachment.uploadGeneration == generation,
        latest.attachment.remoteAttachmentID == current.remoteAttachmentID,
        latest.attachment.status == .uploading
      {
        let fraction = latest.attachment.uploadFraction(
          partSize: manager.configuration.partSizeBytes, sentBytes: bytes)
        if fraction > latest.progress { rowStates[key]?.progress = fraction }
      }
      try? await Task.sleep(for: .milliseconds(250))
    }
  }

  // MARK: - Actions

  public func attach(
    sourceURL: URL,
    setLogID: UUID,
    studentID: UUID,
    trainingDate: Date? = nil
  ) async {
    lastErrorMessage = nil
    do {
      _ = try await manager.enqueue(
        sourceURL: sourceURL,
        setLogID: setLogID,
        studentID: studentID,
        trainingDate: trainingDate
      )
    } catch let error as VideoUploadError {
      lastErrorMessage = Self.message(for: error)
      lastErrorDraftID = nil
    } catch {
      reportVideoProcessingFailure()
    }
  }

  public func retry(setLogID: UUID) async {
    await retry(setLogID: setLogID, resolvePendingSet: nil)
  }

  func retry(
    setLogID: UUID, resolvePendingSet: ((VideoAttachment) -> UUID?)?
  ) async {
    let record: VideoAttachment?
    if let state = rowStates[setLogID] {
      record = state.attachment
    } else {
      record = try? await manager.repository.fetch(setLogID: setLogID)
        .filter(VideoDeliveryPresentation.hasFailure).max { $0.recordedAt < $1.recordedAt }
    }
    guard let record else { return }
    if record.pendingDraftID != nil {
      if let resolvePendingSet {
        await retryPending(record) { resolvePendingSet(record) }
      } else {
        await retryPending(record, workout: workoutForRetries)
      }
      return
    }
    clearProcessingFailure()
    await manager.retry(attachmentID: record.id)
  }

  @discardableResult
  public func remove(setLogID: UUID, confirmedReplayID: UUID? = nil) async -> Bool {
    guard let state = rowStates[setLogID] else { return false }
    let id = confirmedReplayID ?? state.attachment.id
    guard state.attachment.id == id else { return false }
    if confirmedReplayID != nil, !beginReplayAction(id) { return false }
    defer { if confirmedReplayID != nil { endReplayAction(id) } }
    guard
      await manager.remove(
        attachmentID: id, waitsForPendingBinding: true, fromReplay: confirmedReplayID != nil)
    else {
      if confirmedReplayID != nil { failedReplayDeletions.insert(id) }
      return false
    }
    if confirmedReplayID != nil { deletedReplays.insert(id) }
    apply(.removed(setLogID: setLogID, attachmentID: id))
    return true
  }

  func replayRow(
    draftID: UUID, trainingDate: Date, slot: VideoAttachment.SetSlot?, setID: UUID?,
    attachmentID: UUID?
  ) -> RowState? {
    if let pending = pendingRowState(draftID: draftID, trainingDate: trainingDate, slot: slot) {
      return pending
    }
    if let attachmentID,
      let bound = rowStates.values.first(where: {
        $0.attachment.id == attachmentID
      })
    {
      return bound
    }
    return setID.flatMap { rowStates[$0] }
  }

  public func clearRetryError() {
    retryErrorMessage = nil
  }

  func playbackSource(attachmentID: UUID, trainingReplay: Bool = false) async throws
    -> VideoAttachmentPlaybackSource?
  {
    try await manager.playbackSource(attachmentID: attachmentID, trainingReplay: trainingReplay)
  }

  func freshRemotePlaybackURL(attachmentID: UUID) async throws -> URL {
    try await manager.freshRemotePlaybackURL(attachmentID: attachmentID)
  }

  // MARK: - Internals

  func apply(_ event: VideoUploadEvent) {
    switch event {
    case .updated(let attachment, let progress):
      if let current = rowStates[attachment.setLogID]?.attachment,
        current.id != attachment.id, current.recordedAt > attachment.recordedAt
      {
        return
      }
      let previous = rowStates[attachment.setLogID]
      let sameTransfer =
        previous?.attachment.id == attachment.id
        && previous?.attachment.uploadGeneration == attachment.uploadGeneration
        && previous?.attachment.remoteAttachmentID == attachment.remoteAttachmentID
        && previous?.attachment.status == .uploading && attachment.status == .uploading
      let confirmed =
        progress ?? attachment.uploadFraction(partSize: manager.configuration.partSizeBytes)
      rowStates[attachment.setLogID] = RowState(
        attachment: attachment,
        progress: sameTransfer ? max(previous?.progress ?? 0, confirmed) : confirmed)
    case .removed(let setLogID, let attachmentID):
      if rowStates[setLogID]?.attachment.id == attachmentID {
        rowStates[setLogID] = nil
      }
    case .deliveredVideoRemoved: break
    case .retryUnavailable(let setLogID, let attachmentID, let reason):
      guard rowStates[setLogID]?.attachment.id == attachmentID else { return }
      _ = reason
      missingAttachment = rowStates[setLogID]?.attachment
      lastErrorMessage = nil
      retryErrorMessage = nil
    }
  }

  private static func message(for error: VideoUploadError) -> String {
    switch error {
    case .durationExceedsLimit(_, let maxSeconds):
      StudentStrings.replacing(.videoAttachmentViewModel003, values: ["\(Int(maxSeconds / 60))"])
    case .exportFailed:
      StudentStrings.localized(.videoAttachmentViewModel004)
    default:
      StudentStrings.localized(.videoAttachmentViewModel001)
    }
  }
}

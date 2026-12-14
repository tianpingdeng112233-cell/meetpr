import CoreModels
import Foundation

enum SetRefMessageLengthPolicy {
  static let maximumBodyUTF16Count = 4_000

  static func isAllowed(_ body: String) -> Bool {
    body.utf16.count <= maximumBodyUTF16Count
  }
}

enum SetRefVideoResolution: Sendable {
  case waiting
  case resolved(UUID?)
}

struct SetRefSendOperation: Sendable {
  var intent: SetRefSendIntent
  var videoResolution: SetRefVideoResolution

  var editableIntent: SetRefSendIntent {
    guard case .resolved(let videoID?) = videoResolution else { return intent }
    return SetRefSendIntent(
      conversationID: intent.conversationID, clientID: intent.clientID, setRef: intent.setRef,
      body: intent.body, video: .ready(videoID: videoID))
  }
}

extension ChatSendCoordinator {
  func makeSetRefIntent(
    in conversationID: UUID, candidate: SetRefShareCandidate, note: String?
  ) throws -> SetRefSendIntent {
    try makeSetRefIntent(
      in: conversationID, source: candidate.source, note: note,
      video: candidate.video.map(SetRefVideoSelection.required))
  }

  public func makeSetRefIntent(
    in conversationID: UUID,
    source: SetRefSourceSnapshot,
    note: String?,
    video: SetRefVideoSelection? = nil
  ) throws -> SetRefSendIntent {
    let setRef = try SetRefV1.normalizingSource(source)
    let body = SetRefCanonicalFormatter.body(for: setRef, note: note)
    guard SetRefMessageLengthPolicy.isAllowed(body) else {
      throw SetRefSendError.messageTooLong
    }
    return SetRefSendIntent(
      conversationID: conversationID,
      clientID: Self.makeClientID(),
      setRef: setRef,
      body: body,
      video: video, pendingNote: source.source == .planned ? note : nil
    )
  }

  /// Enqueues an already-frozen intent. Repeated calls with the same intent
  /// reuse its client ID and cannot create a second in-flight operation.
  @discardableResult
  public func sendSetRef(_ intent: SetRefSendIntent, visit: MessageVisit? = nil) -> String {
    let videoResolution: SetRefVideoResolution
    switch intent.video {
    case .none:
      videoResolution = .resolved(nil)
    case .ready(let videoID):
      videoResolution = .resolved(videoID)
    case .uploading, .required, .needsTrainingRetry:
      videoResolution = .waiting
    }
    return enqueue(
      .text(intent.body),
      in: intent.conversationID,
      clientID: intent.clientID,
      setRefOperation: SetRefSendOperation(
        intent: intent,
        videoResolution: videoResolution
      ), visit: visit ?? MessageVisit(kind: "share")
    )
  }

  public func stageSetRef(_ intent: SetRefSendIntent) {
    stagedSetRefsByConversationID[intent.conversationID] = intent
  }

  public func stagedSetRef(in conversationID: UUID) -> SetRefSendIntent? {
    stagedSetRefsByConversationID[conversationID]
  }

  public func discardStagedSetRef(in conversationID: UUID) {
    stagedSetRefsByConversationID[conversationID] = nil
  }

  /// Sends a staged snapshot with the note currently in the composer.
  ///
  /// The snapshot, upload selection, and client ID remain the values frozen at
  /// confirmation time. Only the canonical body is regenerated to append the
  /// student's optional note.
  @discardableResult
  public func sendStagedSetRef(
    in conversationID: UUID,
    note: String?
  ) throws -> String {
    guard let staged = stagedSetRefsByConversationID[conversationID] else {
      throw SetRefSendError.missingStagedIntent
    }
    let body = SetRefCanonicalFormatter.body(for: staged.setRef, note: note)
    guard SetRefMessageLengthPolicy.isAllowed(body) else {
      throw SetRefSendError.messageTooLong
    }
    stagedSetRefsByConversationID[conversationID] = nil
    let intent = SetRefSendIntent(
      conversationID: staged.conversationID,
      clientID: staged.clientID,
      setRef: staged.setRef,
      body: body,
      video: staged.video, pendingNote: note
    )
    return sendSetRef(intent)
  }

  func resolveSharedSet(
    _ operation: SetRefSendOperation, key: ChatSendOperationKey, videoID: UUID?
  ) async throws -> SetRefSendIntent {
    let intent = operation.intent
    guard intent.setRef.source == .planned, let videoID else { return intent }
    guard case .required(let video) = intent.video,
      let bound = await video.boundSource?(), bound.source == .logged, let id = bound.setLogId
    else { throw SetRefSendError.videoUploadFailed }
    try Task.checkCancellation()
    let reference = try SetRefV1.normalizingSource(bound)
    let body = SetRefCanonicalFormatter.body(for: reference, note: intent.pendingNote)
    guard SetRefMessageLengthPolicy.isAllowed(body) else { throw SetRefSendError.messageTooLong }
    let frozen = SetRefSendIntent(
      conversationID: intent.conversationID, clientID: intent.clientID,
      setRef: reference, body: body, video: .ready(videoID: videoID))
    setRefOperations[key]?.intent = frozen
    visits[key]?.bound(to: id)
    return frozen
  }

  func resolveVideoID(
    for operation: SetRefSendOperation,
    key: ChatSendOperationKey
  ) async throws -> UUID? {
    switch operation.videoResolution {
    case .resolved(let videoID):
      return videoID
    case .waiting:
      break
    }

    // An upload stream is single-use. Re-resolve the same attachment on explicit retry.
    let selection: SetRefVideoSelection?
    if case .required(let video) = operation.intent.video {
      selection = await video.selection()
      try Task.checkCancellation()
    } else {
      selection = operation.intent.video
    }
    if case .needsTrainingRetry = selection { throw SetRefSendError.needsTrainingRetry }
    if case .ready(let videoID) = selection {
      setRefOperations[key]?.videoResolution = .resolved(videoID)
      return videoID
    }
    guard case .uploading(let localAttachmentID, let events) = selection else {
      throw SetRefSendError.videoUploadFailed
    }

    return try await waitForVideo(events, localAttachmentID: localAttachmentID, key: key)
  }

  private func waitForVideo(
    _ events: AsyncStream<SetRefVideoUploadEvent>, localAttachmentID: UUID,
    key: ChatSendOperationKey
  ) async throws -> UUID {
    for await event in events {
      try Task.checkCancellation()
      switch event {
      case .ready(let eventAttachmentID, let videoID)
      where eventAttachmentID == localAttachmentID:
        if var current = setRefOperations[key] {
          current.videoResolution = .resolved(videoID)
          setRefOperations[key] = current
        }
        return videoID
      case .failed(let eventAttachmentID) where eventAttachmentID == localAttachmentID:
        throw SetRefSendError.videoUploadFailed
      case .removed(let eventAttachmentID) where eventAttachmentID == localAttachmentID:
        throw SetRefSendError.videoUploadRemoved
      default:
        continue
      }
    }

    try Task.checkCancellation()
    throw SetRefSendError.videoUploadEnded
  }
}

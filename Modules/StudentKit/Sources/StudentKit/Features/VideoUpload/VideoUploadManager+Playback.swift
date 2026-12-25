import Foundation

extension VideoUploadManager {
  func playbackSource(attachmentID: UUID, trainingReplay: Bool = false) async throws
    -> VideoAttachmentPlaybackSource?
  {
    guard let attachment = try await repository.fetch(id: attachmentID) else { return nil }
    // Before export completes, the durable original is the only playable copy.
    if trainingReplay, attachment.status != .uploaded, attachment.sizeBytes == 0,
      let retained = retainedSourceURL(recordID: attachmentID)
    {
      return .local(retained)
    }
    let localURL = attachment.localFileName.map { filesDirectory.appending(path: $0) }
    let localFileExists = localURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    if let localSource = VideoAttachmentPlaybackSourceSelector.select(
      localURL: localURL,
      localFileExists: localFileExists,
      remoteURL: nil
    ) {
      return localSource
    }

    if trainingReplay, attachment.status != .uploaded,
      let retained = retainedSourceURL(recordID: attachmentID)
    {
      return .local(retained)
    }
    let remoteURL = try await repository.playbackURL(for: attachment)
    return VideoAttachmentPlaybackSourceSelector.select(
      localURL: localURL,
      localFileExists: false,
      remoteURL: remoteURL
    )
  }

  func freshRemotePlaybackURL(attachmentID: UUID) async throws -> URL {
    guard let attachment = try await repository.fetch(id: attachmentID),
      let url = try await repository.playbackURL(for: attachment)
    else {
      throw VideoAttachmentPlaybackError.unavailable
    }
    return url
  }
}

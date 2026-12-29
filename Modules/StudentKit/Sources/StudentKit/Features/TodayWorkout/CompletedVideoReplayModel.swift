import ChatUI
import CoreModels
import Foundation
import Observation

@MainActor @Observable
final class CompletedVideoReplayModel {
  struct Request: Identifiable {
    let id = UUID()
    let video: CompletedSetVideo
    let badge: VideoBadgeInfo
    var duringTraining = false
    var setLogID: UUID?
  }

  private(set) var videos: [StudentVideo] = []
  private(set) var videosLoaded = false
  private var attachments: [UUID: VideoAttachment] = [:]
  @ObservationIgnored private var deletedReplayVideoIDs: Set<UUID> = []
  var selected: Request?
  let feedback: FeedbackInboxViewModel?
  private var owner: UUID?
  private let services: VideoUploadServices
  let allowsRetry: Bool
  @ObservationIgnored nonisolated(unsafe) private var observer: Task<Void, Never>?

  init(services: VideoUploadServices, feedback: FeedbackInboxViewModel?, allowsRetry: Bool = true) {
    self.allowsRetry = allowsRetry
    self.services = services
    self.feedback = feedback
  }

  deinit { observer?.cancel() }

  var local: [VideoAttachment] { Array(attachments.values) }

  func load(studentID: UUID) async {
    owner = studentID
    if observer == nil {
      let events = await services.manager.events()
      if let stored = try? await services.manager.repository.fetchAll(studentID: studentID) {
        attachments = Dictionary(uniqueKeysWithValues: stored.map { ($0.id, $0) })
      }
      observer = Task { [weak self] in
        for await event in events {
          guard !Task.isCancelled else { return }
          self?.apply(event, studentID: studentID)
        }
      }
    }
    if let repository = services.replayRepository,
      let remote = try? await repository.fetchVideos(studentID: studentID)
    {
      // A list requested before DELETE can arrive after the camera icon has cleared.
      videos = remote.filter { !deletedReplayVideoIDs.contains($0.id) }
      videosLoaded = true
    } else if !Task.isCancelled {
      videosLoaded = false
    }
    await feedback?.load(studentID: studentID)
  }

  func historyVideo(setLogID: UUID?) -> CompletedSetVideo? {
    // Unbound students may replay delivered clips, but cannot retry a failed replacement.
    let candidates = allowsRetry ? local : local.filter { $0.status == .uploaded }
    return CompletedSetVideo.resolve(setLogID: setLogID, videos: videos, local: candidates)
  }

  func uploadState(setLogID: UUID?) -> VideoAttachment? {
    guard allowsRetry, let setLogID else { return nil }
    let latest = local.filter { $0.setLogID == setLogID }.max { $0.recordedAt < $1.recordedAt }
    guard let latest, VideoDeliveryPresentation.hasFailure(latest) else { return nil }
    return latest
  }

  func open(
    _ video: CompletedSetVideo, badge: VideoBadgeInfo, duringTraining: Bool = false,
    setLogID: UUID? = nil
  ) {
    selected = Request(
      video: video, badge: badge, duringTraining: duringTraining, setLogID: setLogID)
  }

  func review(for video: CompletedSetVideo) -> CoachFeedback? {
    let remoteID: UUID?
    switch video {
    case .local(let id): remoteID = attachments[id]?.remoteAttachmentID
    case .remote(let id): remoteID = id
    }
    return CompletedSetVideo.latestFeedback(videoID: remoteID, items: feedback?.items ?? [])
  }

  func speedReplay(for video: CompletedSetVideo) async -> BarSpeedReplay? {
    guard BarSpeedAccess.enabled else { return nil }
    switch video {
    case .local(let id):
      guard let attachment = attachments[id] else { return nil }
      var current: BarSpeedCurrentSet?
      if let selected, selected.video == video, let owner, let setID = selected.setLogID {
        current = .init(student: owner, id: setID, badge: selected.badge)
      }
      return await services.manager.barSpeedReplay(attachment, current: current)
    case .remote(let id):
      guard let owner, let result = await BarSpeedStore.shared.load(student: owner, video: id)
      else { return nil }
      return .init(video: id, record: result, source: nil)
    }
  }

  func source(for video: CompletedSetVideo) async throws -> VideoAttachmentPlaybackSource {
    switch video {
    case .local(let id):
      guard let source = try await services.manager.playbackSource(attachmentID: id) else {
        throw VideoAttachmentPlaybackError.unavailable
      }
      return source
    case .remote(let id):
      let url = try await freshURL(for: .remote(id))
      return url.isFileURL ? .local(url) : .remote(url)
    }
  }

  func freshURL(for video: CompletedSetVideo) async throws -> URL {
    switch video {
    case .local(let id):
      return try await services.manager.freshRemotePlaybackURL(attachmentID: id)
    case .remote(let id):
      guard let repository = services.replayRepository else {
        throw VideoAttachmentPlaybackError.unavailable
      }
      return try await repository.playbackURL(videoID: id)
    }
  }

  private func apply(_ event: VideoUploadEvent, studentID: UUID) {
    switch event {
    case .updated(let attachment, _) where attachment.studentID == studentID:
      attachments[attachment.id] = attachment
    case .deliveredVideoRemoved(let id, let fromReplay):
      if fromReplay { deletedReplayVideoIDs.insert(id) }
      videos.removeAll { $0.id == id }
    case .removed(_, let attachmentID):
      if let remoteID = attachments[attachmentID]?.remoteAttachmentID {
        videos.removeAll { $0.id == remoteID }
      }
      attachments[attachmentID] = nil
    default: break
    }
  }
}

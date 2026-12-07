import CoreModels
import Foundation
import Networking
import OSLog
import RepositoryContracts

/// File-backed attachment store + backend playback URLs (spec 027).
///
/// Records (including the setLog ↔ attachment association) persist to a JSON
/// file under `Documents/video_attachments/` — the LocalE1RMRepository
/// precedent — because backend spec 004 keeps attachments association-free.
/// Only `playbackURL` talks to the backend (`GET /uploads/:id/url`).
public actor BackendVideoAttachmentRepository: VideoAttachmentRepository {
  private static let logger = Logger(
    subsystem: "com.meetpr.app.studentkit", category: "video-store")
  private let api: APIClient
  private let session: any SessionStateReader
  private let filesDirectory: URL
  private let directory: URL
  private var cached: [VideoAttachment]?

  private let encoder: JSONEncoder
  private let decoder: JSONDecoder

  public init(api: APIClient, session: any SessionStateReader, directory: URL? = nil) {
    self.api = api
    self.session = session
    self.directory =
      directory
      ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("video_attachments", isDirectory: true)
    filesDirectory = directory ?? URL.documentsDirectory.appending(path: "video_uploads/files")
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys]
    self.encoder = encoder
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    self.decoder = decoder
  }

  // MARK: - VideoAttachmentRepository

  public func save(_ attachment: VideoAttachment) async throws {
    var all = try load()
    if let index = all.firstIndex(where: { $0.id == attachment.id }) {
      all[index] = attachment
    } else {
      all.append(attachment)
    }
    try persist(all)
  }

  public func persistUploadedPart(
    _ part: VideoUploadedPart,
    recordID: UUID,
    expectedUploadGeneration: Int
  ) async throws -> VideoAttachment? {
    var all = try load()
    guard let index = all.firstIndex(where: { $0.id == recordID }),
      all[index].uploadGeneration == expectedUploadGeneration
    else { return nil }
    all[index].confirmUploadedPart(part)
    let attachment = all[index]
    try persist(all)
    return attachment
  }

  public func fetch(id: UUID) async throws -> VideoAttachment? {
    try load().first { $0.id == id }
  }

  public func fetch(setLogID: UUID) async throws -> [VideoAttachment] {
    try load()
      .filter { $0.setLogID == setLogID }
      .sorted { $0.recordedAt < $1.recordedAt }
  }

  public func fetchAll(studentID: UUID) async throws -> [VideoAttachment] {
    try load()
      .filter { $0.studentID == studentID }
      .sorted { $0.recordedAt < $1.recordedAt }
  }

  public func delete(id: UUID) async throws {
    var all = try load()
    all.removeAll { $0.id == id }
    try persist(all)
  }

  public func playbackURL(for attachment: VideoAttachment) async throws -> URL? {
    guard attachment.status == .uploaded, let remoteID = attachment.remoteAttachmentID else {
      return nil
    }
    let token = try await session.accessToken()
    let response = try await api.attachmentURL(attachmentID: remoteID, accessToken: token)
    return URL(string: response.url)
  }

  // MARK: - File IO

  private var fileURL: URL { directory.appendingPathComponent("attachments.json") }

  // Missing file = genuinely empty store. Decode failures must throw so a
  // corrupt file never silently erases upload history on the next save.
  private func load() throws -> [VideoAttachment] {
    if let cached { return cached }
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      cached = []
      return []
    }
    var loaded = try decoder.decode([VideoAttachment].self, from: Data(contentsOf: fileURL))
    if loaded.contains(where: { $0.transfer.version == 0 }) {
      for index in loaded.indices where loaded[index].transfer.version == 0 {
        migrate(&loaded[index])
      }
      do {
        try persist(loaded)
      } catch {
        Self.logger.error(
          "Video attachment migration write deferred (code \((error as NSError).code))")
      }
    }
    cached = loaded
    return loaded
  }

  private func migrate(_ record: inout VideoAttachment) {
    record.transfer = VideoTransferState()
    guard record.status != .uploaded else { return }
    let normal = filesDirectory.appending(
      path: record.localFileName ?? "\(record.id.uuidString).mp4")
    let exported = (try? normal.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    if record.pendingDraftID != nil {
      let files = (try? FileManager.default.contentsOfDirectory(atPath: filesDirectory.path)) ?? []
      record.status =
        files.contains { $0.hasPrefix("\(record.id.uuidString).source.") } ? .pending : .failed
    } else if exported == 0 {
      let source =
        (try? FileManager.default.contentsOfDirectory(atPath: filesDirectory.path))?
        .contains { $0.hasPrefix("\(record.id.uuidString).source.") } ?? false
      if !source { record.status = .failed }
    } else if record.firstUploadFailureAt != nil, record.sizeBytes == Int64(exported) {
      record.status = .pending
      record.transfer.hadNetworkFailure = true
    }
  }

  private func persist(_ attachments: [VideoAttachment]) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try encoder.encode(attachments).write(to: fileURL, options: .atomic)
    cached = attachments
  }
}

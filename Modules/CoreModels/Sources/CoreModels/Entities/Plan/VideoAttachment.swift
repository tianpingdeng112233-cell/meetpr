import Foundation

/// A set-recording video the student attached to a logged set (spec 027).
///
/// V0.1 wiring note: the backend attachment pipeline (backend spec 004) stores
/// generic attachments with no set-log association column, so this entity is
/// the *local* source of truth for the setLog ↔ attachment link. It persists
/// to a JSON file on device; `remoteAttachmentID` points at the backend
/// `attachments` row once the upload has been initiated.
public struct VideoAttachment: Codable, Hashable, Sendable, Identifiable {
  /// Local upload lifecycle. Pending/uploading records remain visually neutral
  /// while background tasks and persisted retry state advance the pipeline.
  public enum Status: String, Codable, Sendable {
    /// Export finished (or queued); upload has not reached the backend yet.
    case pending
    /// Parts are being PUT to OSS right now.
    case uploading
    /// Backend confirmed `complete`; the attachment is `ready` server-side.
    case uploaded
    /// The retry time box ended or a deterministic failure occurred.
    case failed
  }

  /// Extra rows receive a new draft ID when reconstructed from server logs.
  public struct SetSlot: Codable, Hashable, Sendable {
    public let planExerciseID: UUID
    public let setIndex: Int

    public init(planExerciseID: UUID, setIndex: Int) {
      self.planExerciseID = planExerciseID
      self.setIndex = setIndex
    }
  }

  public let id: UUID
  /// Local association to `StudentSetLog.id` — see the wiring note above.
  public var setLogID: UUID
  /// While non-nil, setLogID is only a local UI key, never a server ID.
  /// Together with trainingDate this pins a retained recording to its original set.
  public var pendingDraftID: UUID?
  public var pendingSetSlot: SetSlot?
  public let studentID: UUID
  /// Backend `attachments.id`, set once `POST /uploads/initiate` succeeded.
  public var remoteAttachmentID: UUID?
  /// Only a foreground recovery for this record’s studentID can release an auth pause.
  public var awaitsStudentLogin = false
  public var status: Status
  public let contentType: String
  public var durationSeconds: Double
  public var sizeBytes: Int64
  /// File name of the exported H.264 video inside the local upload directory.
  public var localFileName: String?
  public let recordedAt: Date
  /// Training day that owns the set log. Unlike `recordedAt`, this remains
  /// correct when a student attaches video while editing a historical day.
  public let trainingDate: Date
  public var uploadedAt: Date?
  /// Number of multipart chunks in the current remote upload session.
  public var uploadPartCount: Int
  /// Presigned targets for the current remote upload session. Keeping these
  /// locally lets a relaunched app submit any part that had not reached the
  /// background session before termination.
  public var uploadPartTargets: [VideoUploadPartTarget]
  /// Successfully uploaded part ETags, persisted after every background task.
  public var uploadedParts: [VideoUploadedPart]
  /// Number of whole-pipeline retries since `firstUploadFailureAt`.
  public var uploadRetryCount: Int
  /// Starts the fixed retry time box and survives app restarts.
  public var firstUploadFailureAt: Date?
  /// Current multipart attempt identity persisted for cold-start recovery.
  /// Once the manager is running, its newer in-memory generation is authoritative.
  public var transfer = VideoTransferState()
  public var uploadGeneration: Int?

  public init(
    id: UUID,
    setLogID: UUID,
    studentID: UUID,
    remoteAttachmentID: UUID? = nil,
    status: Status,
    contentType: String,
    durationSeconds: Double,
    sizeBytes: Int64,
    localFileName: String? = nil,
    recordedAt: Date,
    trainingDate: Date? = nil,
    uploadedAt: Date? = nil,
    uploadPartCount: Int = 0,
    uploadPartTargets: [VideoUploadPartTarget] = [],
    uploadedParts: [VideoUploadedPart] = [],
    uploadRetryCount: Int = 0,
    firstUploadFailureAt: Date? = nil,
    uploadGeneration: Int? = nil,
    pendingDraftID: UUID? = nil,
    pendingSetSlot: SetSlot? = nil
  ) {
    self.id = id
    self.setLogID = setLogID
    self.pendingDraftID = pendingDraftID
    self.pendingSetSlot = pendingSetSlot
    self.studentID = studentID
    self.remoteAttachmentID = remoteAttachmentID
    self.status = status
    self.contentType = contentType
    self.durationSeconds = durationSeconds
    self.sizeBytes = sizeBytes
    self.localFileName = localFileName
    self.recordedAt = recordedAt
    self.trainingDate = trainingDate ?? recordedAt
    self.uploadedAt = uploadedAt
    self.uploadPartCount = uploadPartCount
    self.uploadPartTargets = uploadPartTargets
    self.uploadedParts = uploadedParts
    self.uploadRetryCount = uploadRetryCount
    self.firstUploadFailureAt = firstUploadFailureAt
    self.uploadGeneration = uploadGeneration
  }

  public mutating func confirmUploadedPart(_ part: VideoUploadedPart) {
    uploadedParts.removeAll { $0.partNumber == part.partNumber }
    uploadedParts.append(part)
    uploadedParts.sort { $0.partNumber < $1.partNumber }
    transfer.sessionRestarts = 0
  }

  public func awaitsSet(draftID: UUID, trainingDate: Date, slot: SetSlot? = nil) -> Bool {
    pendingDraftID != nil && self.trainingDate == trainingDate
      && (pendingDraftID == draftID || (slot != nil && pendingSetSlot == slot))
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case setLogID
    case pendingDraftID
    case pendingSetSlot
    case studentID
    case remoteAttachmentID
    case status
    case contentType
    case durationSeconds
    case sizeBytes
    case localFileName
    case recordedAt
    case trainingDate
    case uploadedAt
    case uploadPartCount
    case uploadPartTargets
    case uploadedParts
    case awaitsStudentLogin
    case uploadRetryCount
    case firstUploadFailureAt
    case transfer
    case uploadGeneration
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(UUID.self, forKey: .id)
    setLogID = try container.decode(UUID.self, forKey: .setLogID)
    pendingDraftID = try container.decodeIfPresent(UUID.self, forKey: .pendingDraftID)
    pendingSetSlot = try container.decodeIfPresent(SetSlot.self, forKey: .pendingSetSlot)
    studentID = try container.decode(UUID.self, forKey: .studentID)
    remoteAttachmentID = try container.decodeIfPresent(UUID.self, forKey: .remoteAttachmentID)
    status = try container.decode(Status.self, forKey: .status)
    contentType = try container.decode(String.self, forKey: .contentType)
    durationSeconds = try container.decode(Double.self, forKey: .durationSeconds)
    sizeBytes = try container.decode(Int64.self, forKey: .sizeBytes)
    localFileName = try container.decodeIfPresent(String.self, forKey: .localFileName)
    recordedAt = try container.decode(Date.self, forKey: .recordedAt)
    trainingDate = try container.decodeIfPresent(Date.self, forKey: .trainingDate) ?? recordedAt
    uploadedAt = try container.decodeIfPresent(Date.self, forKey: .uploadedAt)
    uploadPartCount = try container.decodeIfPresent(Int.self, forKey: .uploadPartCount) ?? 0
    uploadPartTargets =
      try container.decodeIfPresent([VideoUploadPartTarget].self, forKey: .uploadPartTargets) ?? []
    uploadedParts =
      try container.decodeIfPresent([VideoUploadedPart].self, forKey: .uploadedParts) ?? []
    awaitsStudentLogin =
      try container.decodeIfPresent(Bool.self, forKey: .awaitsStudentLogin) ?? false
    uploadRetryCount = try container.decodeIfPresent(Int.self, forKey: .uploadRetryCount) ?? 0
    firstUploadFailureAt = try container.decodeIfPresent(Date.self, forKey: .firstUploadFailureAt)
    transfer =
      try container.decodeIfPresent(VideoTransferState.self, forKey: .transfer)
      ?? VideoTransferState(version: 0)
    uploadGeneration = try container.decodeIfPresent(Int.self, forKey: .uploadGeneration)
  }
}

public struct VideoUploadPartTarget: Codable, Hashable, Sendable {
  public let partNumber: Int
  public let url: URL

  public init(partNumber: Int, url: URL) {
    self.partNumber = partNumber
    self.url = url
  }
}

public struct VideoUploadedPart: Codable, Hashable, Sendable {
  public let partNumber: Int
  public let etag: String

  public init(partNumber: Int, etag: String) {
    self.partNumber = partNumber
    self.etag = etag
  }
}

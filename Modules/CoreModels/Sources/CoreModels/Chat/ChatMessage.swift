import Foundation

public struct ChatMessage: Codable, Identifiable, Hashable, Sendable {
  public let id: UUID
  public let conversationID: UUID
  public let seq: Int
  public let senderID: UUID
  public let kind: ChatMessageKind
  public let removed: Bool?
  public let text: String?
  public let attachmentID: UUID?
  public let imageURL: URL?
  public let imageExpiresIn: Int?
  public let exerciseRef: ExerciseRefV1?
  public let setRef: SetRefV1?
  public let videoID: UUID?
  public let videoURL: URL?
  public let videoExpiresIn: Int?
  public let posterURL: URL?
  public let durationSeconds: Int?
  public let clientID: String
  public let createdAt: Date

  public var isRemoved: Bool { removed == true }

  public init(
    id: UUID,
    conversationID: UUID,
    seq: Int,
    senderID: UUID,
    kind: ChatMessageKind,
    removed: Bool? = nil,
    text: String?,
    attachmentID: UUID?,
    imageURL: URL?,
    imageExpiresIn: Int?,
    exerciseRef: ExerciseRefV1? = nil,
    setRef: SetRefV1? = nil,
    videoID: UUID? = nil,
    videoURL: URL? = nil,
    videoExpiresIn: Int? = nil,
    posterURL: URL? = nil,
    durationSeconds: Int? = nil,
    clientID: String,
    createdAt: Date
  ) {
    self.id = id
    self.conversationID = conversationID
    self.seq = seq
    self.senderID = senderID
    self.kind = kind
    self.removed = removed
    self.text = text
    self.attachmentID = attachmentID
    self.imageURL = imageURL
    self.imageExpiresIn = imageExpiresIn
    self.exerciseRef = exerciseRef
    self.setRef = setRef
    self.videoID = videoID
    self.videoURL = videoURL
    self.videoExpiresIn = videoExpiresIn
    self.posterURL = posterURL
    self.durationSeconds = durationSeconds
    self.clientID = clientID
    self.createdAt = createdAt
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(UUID.self, forKey: .id)
    conversationID = try container.decode(UUID.self, forKey: .conversationID)
    seq = try container.decode(Int.self, forKey: .seq)
    senderID = try container.decode(UUID.self, forKey: .senderID)
    kind = try container.decode(ChatMessageKind.self, forKey: .kind)
    removed = try container.decodeIfPresent(Bool.self, forKey: .removed)
    text = try container.decodeIfPresent(String.self, forKey: .text)
    attachmentID = try container.decodeIfPresent(UUID.self, forKey: .attachmentID)
    imageURL = try container.decodeIfPresent(URL.self, forKey: .imageURL)
    imageExpiresIn = try container.decodeIfPresent(Int.self, forKey: .imageExpiresIn)
    exerciseRef = try? container.decode(ExerciseRefV1.self, forKey: .exerciseRef)
    setRef = try? container.decode(SetRefV1ReadValue.self, forKey: .setRef).value
    videoID = try container.decodeIfPresent(UUID.self, forKey: .videoID)
    videoURL = try container.decodeIfPresent(URL.self, forKey: .videoURL)
    videoExpiresIn = try container.decodeIfPresent(Int.self, forKey: .videoExpiresIn)
    posterURL = try? container.decodeIfPresent(URL.self, forKey: .posterURL)
    durationSeconds = try container.decodeIfPresent(Int.self, forKey: .durationSeconds)
    clientID = try container.decode(String.self, forKey: .clientID)
    createdAt = try container.decode(Date.self, forKey: .createdAt)
  }

  public var isStandaloneVideo: Bool {
    kind == .text && videoID != nil && setRef == nil && exerciseRef == nil
  }

  public var hasChatVideo: Bool { isStandaloneVideo || (setRef != nil && videoURL != nil) }

  private enum CodingKeys: String, CodingKey {
    case id
    case conversationID = "conversationId"
    case seq
    case senderID = "senderId"
    case kind
    case removed
    case text
    case attachmentID = "attachmentId"
    case imageURL = "imageUrl"
    case imageExpiresIn
    case exerciseRef
    case setRef
    case videoID = "videoId"
    case videoURL = "videoUrl"
    case videoExpiresIn
    case posterURL = "posterUrl"
    case durationSeconds
    case clientID = "clientId"
    case createdAt
  }
}

/// Tolerant read-only decoder for a v1 set-reference wire value.
///
/// `SetRefV1` remains strict when decoded directly for write-side validation.
/// This wrapper ignores unknown keys, then constructs the same validated domain
/// value so additive v1 server fields do not hide an otherwise valid card.
public struct SetRefV1ReadValue: Decodable, Sendable {
  public let value: SetRefV1

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    for key in CodingKeys.allCases where !container.contains(key) {
      throw SetRefValidationError.missingField(key.stringValue)
    }
    value = try SetRefV1(
      version: container.decode(Int.self, forKey: .version),
      source: container.decode(SetRefSource.self, forKey: .source),
      exerciseName: container.decode(String.self, forKey: .exerciseName),
      setNumber: container.decode(Int.self, forKey: .setNumber),
      setTotal: container.decodeIfPresent(Int.self, forKey: .setTotal),
      weightKg: container.decodeIfPresent(String.self, forKey: .weightKg),
      reps: container.decodeIfPresent(Int.self, forKey: .reps),
      repsMax: container.decodeIfPresent(Int.self, forKey: .repsMax),
      rpe: container.decodeIfPresent(String.self, forKey: .rpe),
      dayDate: container.decode(String.self, forKey: .dayDate),
      setLogId: container.decodeIfPresent(UUID.self, forKey: .setLogID),
      planSetId: container.decodeIfPresent(UUID.self, forKey: .planSetID)
    )
  }

  private enum CodingKeys: String, CodingKey, CaseIterable {
    case version = "v"
    case source
    case exerciseName
    case setNumber
    case setTotal
    case weightKg
    case reps
    case repsMax
    case rpe
    case dayDate
    case setLogID = "setLogId"
    case planSetID = "planSetId"
  }
}

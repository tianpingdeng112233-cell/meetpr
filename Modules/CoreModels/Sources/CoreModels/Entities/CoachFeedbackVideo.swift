import Foundation

/// Metadata for the training video a coach feedback item refers to.
///
/// Everything but `id` is optional on purpose. Server-side this metadata comes
/// from left joins (attachment → set log → exercise), and a freely recorded
/// clip — one uploaded without a `set_log_id`, which spec 025 explicitly allows
/// feedback on — resolves every one of them to null. Declaring any of these
/// non-optional would fail the whole `items` decode on such a row and blank the
/// student's entire inbox, not just this card.
public struct CoachFeedbackVideo: Codable, Hashable, Sendable, Identifiable {
  public let id: UUID
  public let exerciseName: String?
  public let exerciseNameEn: String?
  public let setIndex: Int?
  public let weightKg: String?
  public let reps: Int?
  public let toFailure: Bool?
  /// Set RPE as the backend's decimal string (e.g. "8.5"); nil on older
  /// payloads or unrated sets, so the badge hides its capsule.
  public let rpe: String?
  public let loggedAt: Date?
  /// Clip duration when the feedback projection can provide it.
  ///
  /// Older backend payloads omit this field, so the student chat keeps it
  /// optional and hides the duration badge when unavailable.
  public let durationSeconds: Int?
  public let posterURL: URL?

  public init(
    id: UUID,
    exerciseName: String? = nil,
    exerciseNameEn: String? = nil,
    setIndex: Int? = nil,
    weightKg: String? = nil,
    reps: Int? = nil, toFailure: Bool? = nil,
    rpe: String? = nil,
    loggedAt: Date? = nil,
    durationSeconds: Int? = nil,
    posterURL: URL? = nil
  ) {
    self.id = id
    self.exerciseName = exerciseName
    self.exerciseNameEn = exerciseNameEn
    self.setIndex = setIndex
    self.weightKg = weightKg
    self.reps = reps
    self.toFailure = toFailure
    self.rpe = rpe
    self.loggedAt = loggedAt
    self.durationSeconds = durationSeconds
    self.posterURL = posterURL
  }
  private enum CodingKeys: String, CodingKey {
    case id, exerciseName, exerciseNameEn, setIndex, weightKg, reps, toFailure, rpe, loggedAt,
      durationSeconds
    case posterURL = "posterUrl"
  }
}

import AVFoundation
import ChatUI
import CoreModels
import Foundation

enum BarSpeedAccess {
  #if MEETPR_VBT
    static let enabled = true
  #else
    static let enabled = false
  #endif

  enum Entry {
    case editor
    case replay(today: Bool, original: Bool, measured: Bool)
  }

  static func allows(
    enabled: Bool, family: LiftFamily?, accessory: Bool, entry: Entry
  ) -> Bool {
    guard enabled, family != nil, !accessory else { return false }
    switch entry {
    case .editor: return true
    case .replay(let today, let original, let measured): return measured || (today && original)
    }
  }
}

extension TodayWorkoutViewModel {
  func barSpeedSet(_ draft: TodayWorkoutSetRowDraft, student: UUID) -> BarSpeedSet? {
    guard BarSpeedAccess.enabled, !draft.isWarmup,
      let exercise = exerciseCatalog.first(where: { $0.id == draft.exerciseID })
        ?? currentDay?.exercises.first(where: { $0.id == draft.planExerciseID })?.exercise,
      let family = exercise.mainLiftFamily,
      exercise.equipment.isEmpty || exercise.equipment.contains(.barbell)
        || exercise.equipment.contains(.specialtyBar),
      BarSpeedAccess.allows(
        enabled: true, family: family, accessory: draft.isAccessory,
        entry: .editor)
    else { return nil }
    var ids = currentDay?.exercises.map(\.id) ?? []
    for row in currentDrafts ?? [] where row.isStudentAdded && !ids.contains(row.planExerciseID) {
      ids.append(row.planExerciseID)
    }
    guard let index = ids.firstIndex(of: draft.planExerciseID) else { return nil }
    return BarSpeedSet(
      studentID: student, setID: draft.loggedSetID ?? draft.id, exerciseID: draft.exerciseID,
      family: family,
      weight: draft.actualWeight, reps: draft.actualReps,
      order: index + 1)
  }
}

struct BarSpeedCurrentSet: Equatable, Sendable {
  let student: UUID
  let id: UUID
  let exercise: UUID?
  let weight: Decimal?
  let reps: Int?

  init(_ set: BarSpeedSet) {
    student = set.studentID
    id = set.setID
    exercise = set.exerciseID
    weight = set.weight
    reps = set.reps
  }

  init(student: UUID, id: UUID, badge: VideoBadgeInfo) {
    self.student = student
    self.id = id
    exercise = nil
    weight = badge.weightKg.map { Decimal($0) }
    reps = badge.reps
  }

  func applying(to pending: BarSpeedSet, video: VideoAttachment) -> BarSpeedSet? {
    guard student == video.studentID, student == pending.studentID,
      id == (video.pendingDraftID ?? video.setLogID),
      exercise == nil || exercise == pending.exerciseID
    else { return nil }
    var set = pending
    set.setID = id
    set.weight = weight
    set.reps = reps
    return set
  }
}

struct BarSpeedSource: Sendable {
  func request(trim: ClosedRange<Double>, circle: PlateCircle, diameter: Double) -> BarSpeedRequest
  {
    .init(
      original: original, trim: trim, circle: circle, diameterMeters: diameter,
      expectedReps: set.reps, family: set.family)
  }

  let set: BarSpeedSet
  let original: URL
  let selection: VideoTrimSelection

  @MainActor func frame(at requested: Double) async throws -> (image: CGImage, actualTime: CMTime) {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: original))
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 1600, height: 1600)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let latest = max(selection.startSeconds, selection.endSeconds - 0.04)
    let seconds = min(requested, latest)
    return try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600))
  }
}

struct BarSpeedReplay: Sendable {
  let video: UUID
  let record: BarSpeedRecord?
  private let candidate: BarSpeedSource?
  private let isToday: @Sendable () -> Bool
  let manager: VideoUploadManager?

  init(
    video: UUID, record: BarSpeedRecord?, source: BarSpeedSource?,
    manager: VideoUploadManager? = nil, isToday: @escaping @Sendable () -> Bool = { true }
  ) {
    self.video = video
    self.record = record
    candidate = source
    self.manager = manager
    self.isToday = isToday
  }

  var source: BarSpeedSource? {
    guard let candidate, isToday(),
      FileManager.default.isReadableFile(atPath: candidate.original.path)
    else { return nil }
    return candidate
  }

  func save(_ measurement: BarSpeedRecord) async throws {
    let store = BarSpeedStore.shared
    try await store.save(measurement, video: video)
    if let manager, let attachment = try? await manager.repository.fetch(id: video),
      attachment.pendingDraftID == nil
    {
      try await store.bind(attachment)
      guard let remote = attachment.remoteAttachmentID, attachment.status == .uploaded
      else { return }
      try await store.link(student: attachment.studentID, video: video, remote: remote)
    }
  }
}

extension VideoUploadManager {
  func barSpeedReplay(
    _ video: VideoAttachment, current: BarSpeedCurrentSet? = nil
  ) async -> BarSpeedReplay? {
    let enabled = BarSpeedAccess.enabled
    guard enabled else { return nil }
    let store = BarSpeedStore.shared
    #if MEETPR_VBT
      await speedWork?.value
    #endif
    let record = await store.load(student: video.studentID, video: video.id)
    var pending = BarSpeedSet.pending(for: video)
    if let current, let saved = pending { pending = current.applying(to: saved, video: video) }
    let original = retainedSourceURL(recordID: video.id)
    guard
      BarSpeedAccess.allows(
        enabled: enabled, family: record?.set.family ?? pending?.family, accessory: false,
        entry: .replay(
          today: Calendar.current.isDate(video.recordedAt, inSameDayAs: now()),
          original: original != nil,
          measured: record != nil))
    else { return nil }
    var source: BarSpeedSource?
    if record == nil, let pending, let original {
      // A set that has not synced yet has no recorded duration, only the movie.
      var duration = video.durationSeconds
      if duration <= 0 {
        duration = (try? await AVURLAsset(url: original).load(.duration).seconds) ?? 0
      }
      if duration > 0 {
        source = .init(
          set: pending, original: original,
          selection: .init(sourceDurationSeconds: duration, maxDurationSeconds: duration))
      }
    }
    return .init(video: video.id, record: record, source: source, manager: self) { [now] in
      Calendar.current.isDate(video.recordedAt, inSameDayAs: now())
    }
  }
}

extension BarSpeedSet {
  // Only needed while the original is eligible for measurement. Never store a movie here.
  private static func key(_ video: VideoAttachment) -> String {
    "meetpr.vbt.pending.\(video.studentID).\(video.id)"
  }

  static func pending(for video: VideoAttachment) -> Self? {
    guard let data = UserDefaults.standard.data(forKey: key(video)) else { return nil }
    return try? JSONDecoder().decode(Self.self, from: data)
  }

  static func remember(_ set: Self?, for video: VideoAttachment) {
    UserDefaults.standard.set(set.flatMap { try? JSONEncoder().encode($0) }, forKey: key(video))
  }

  #if MEETPR_VBT
    // A separate hint preserves measured footage if the draft marker is lost.
    static func hasReading(_ video: VideoAttachment) -> Bool {
      UserDefaults.standard.bool(forKey: "meetpr.vbt.measured.\(video.studentID).\(video.id)")
    }

    static func markReading(student: UUID, video: UUID, present: Bool) {
      UserDefaults.standard.set(
        present ? true : nil, forKey: "meetpr.vbt.measured.\(student).\(video)")
    }

    static func retainsOriginal(_ video: VideoAttachment, now: Date) -> Bool {
      hasReading(video)
        || (Calendar.current.isDate(video.recordedAt, inSameDayAs: now)
          && pending(for: video) != nil)
    }
  #endif
}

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

  static func allowsEditor(enabled: Bool, family: LiftFamily?, accessory: Bool) -> Bool {
    enabled && family != nil && !accessory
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
      BarSpeedAccess.allowsEditor(enabled: true, family: family, accessory: draft.isAccessory)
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

extension VideoSubmission {
  func speedSource(original: URL, selection: VideoTrimSelection, badge: VideoBadgeInfo)
    -> BarSpeedSource?
  {
    // The submission can outlive a change to the row. Read the editor's current values.
    guard var set = speedSet else { return nil }
    set.weight = badge.weightKg.map { Decimal($0) }
    set.reps = badge.reps
    return BarSpeedSource(set: set, original: original, selection: selection)
  }
}

struct BarSpeedSource: Sendable {
  func request(circle: PlateCircle, diameter: Double) -> BarSpeedRequest {
    .init(
      original: original, trim: selection.startSeconds...selection.endSeconds,
      circle: circle, diameterMeters: diameter,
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
  let record: BarSpeedRecord
}

struct BarSpeedReplacement {
  let submission: VideoSubmission
  let badge: VideoBadgeInfo

  init?(video: VideoAttachment, set: BarSpeedSet?, badge: VideoBadgeInfo?) {
    guard BarSpeedAccess.enabled, let set, let badge,
      video.studentID == set.studentID, (video.pendingDraftID ?? video.setLogID) == set.setID
    else { return nil }
    submission = VideoSubmission(studentID: video.studentID, target: nil, speedSet: set)
    self.badge = badge
  }
}

extension VideoAttachmentViewModel {
  func speedHandoff(_ submission: VideoSubmission?) -> BarSpeedHandoff? {
    #if MEETPR_VBT
      guard let measurement = submission?.speedRecord else { return nil }
      return BarSpeedHandoff(measurement: measurement) { [weak self] in
        self?.speedSaveFailed = true
      }
    #else
      return nil
    #endif
  }
}

struct BarSpeedHandoff: Sendable {
  let measurement: BarSpeedRecord
  let failed: @MainActor @Sendable () -> Void
}

extension VideoUploadManager {
  func barSpeedReplay(student: UUID, video: UUID) async -> BarSpeedReplay? {
    #if MEETPR_VBT
      await speedWork?.value
      guard let record = await BarSpeedStore.shared.load(student: student, video: video) else {
        return nil
      }
      return BarSpeedReplay(video: video, record: record)
    #else
      return nil
    #endif
  }

  func barSpeedReplay(_ video: VideoAttachment) async -> BarSpeedReplay? {
    await barSpeedReplay(student: video.studentID, video: video.id)
  }

  #if MEETPR_VBT
    // Queue disk writes in attachment order. Only replay waits for the tail.
    func scheduleSpeedWork(_ operation: @escaping @Sendable (BarSpeedStore) async throws -> Void) {
      let previous = speedWork
      speedWork = Task {
        await previous?.value
        try? await operation(.shared)
      }
    }

    func updateSpeed(_ handoff: BarSpeedHandoff?, for video: VideoAttachment, replacing: Bool) {
      guard replacing || handoff != nil else { return }
      scheduleSpeedWork { store in
        if replacing { await store.invalidate(student: video.studentID, video: video.id) }
        guard let handoff, handoff.measurement.set.studentID == video.studentID,
          !replacing || handoff.measurement.set.setID == (video.pendingDraftID ?? video.setLogID)
        else { return }
        do {
          try await store.save(handoff.measurement, video: video.id)
        } catch {
          await handoff.failed()
        }
      }
    }
  #endif
}

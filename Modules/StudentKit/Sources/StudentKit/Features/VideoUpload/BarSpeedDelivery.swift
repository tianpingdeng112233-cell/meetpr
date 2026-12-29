import ChatUI
import CoreModels
import Foundation

struct BarSpeedReplacement {
  let submission: VideoSubmission
  let badge: VideoBadgeInfo

  init?(video: VideoAttachment, set: BarSpeedSet?, badge: VideoBadgeInfo?) {
    guard BarSpeedAccess.enabled, let set, let badge,
      video.pendingDraftID == nil, video.studentID == set.studentID, video.setLogID == set.setID
    else { return nil }
    submission = VideoSubmission(studentID: video.studentID, target: nil, speedSet: set)
    self.badge = badge
  }
}

extension VideoAttachmentViewModel {
  func speedHandoff(_ submission: VideoSubmission?) -> BarSpeedHandoff? {
    #if MEETPR_VBT
      guard let submission, let set = submission.speedSet else { return nil }
      return BarSpeedHandoff(set: set, measurement: submission.speedRecord) { [weak self] in
        self?.speedSaveFailed = true
      }
    #else
      return nil
    #endif
  }
}

struct BarSpeedHandoff: Sendable {
  let set: BarSpeedSet
  let measurement: BarSpeedRecord?
  let failed: @MainActor @Sendable () -> Void
}

#if MEETPR_VBT
  extension VideoUploadManager {
    // Maintain selection → binding → receipt order even if disk I/O stalls.
    // Only replay and maintenance wait for the tail, never an upload.
    func scheduleSpeedWork(_ operation: @escaping @Sendable () async -> Void) {
      let previous = speedWork
      speedWork = Task {
        await previous?.value
        await operation()
      }
    }

    func saveSpeed(_ handoff: BarSpeedHandoff?, for record: VideoAttachment) {
      guard let handoff, let measurement = handoff.measurement else { return }
      scheduleSpeedWork {
        do {
          try await BarSpeedStore.shared.save(measurement, video: record.id)
        } catch {
          await handoff.failed()
        }
      }
    }

    func replaceSpeed(_ handoff: BarSpeedHandoff?, for video: VideoAttachment) {
      let valid = handoff.flatMap { candidate in
        video.pendingDraftID == nil && candidate.set.studentID == video.studentID
          && candidate.set.setID == video.setLogID ? candidate : nil
      }
      BarSpeedSet.remember(valid?.set, for: video)
      scheduleSpeedWork {
        await BarSpeedStore.shared.invalidate(student: video.studentID, video: video.id)
      }
      if let valid, valid.measurement?.set == valid.set {
        saveSpeed(valid, for: video)
      }
    }

    func bindMeasurement(to record: VideoAttachment) {
      if var set = BarSpeedSet.pending(for: record) {
        set.setID = record.setLogID
        BarSpeedSet.remember(set, for: record)
      } else if !BarSpeedSet.hasReading(record) {
        return
      }
      scheduleSpeedWork { try? await BarSpeedStore.shared.bind(record) }
    }

    func finishBarSpeedDelivery(_ uploaded: VideoAttachment, remoteID: UUID) async {
      guard playsRetainedSource(uploaded) else {
        _ = await removeRetainedSourceFilesOrPersistCleanupIntent(recordID: uploaded.id)
        return
      }
      scheduleSpeedWork { [self] in
        try? await BarSpeedStore.shared.link(
          student: uploaded.studentID, video: uploaded.id, remote: remoteID)
        _ = await removeLocalFileOrPersistCleanupIntent(
          at: self.exportedFileURL(recordID: uploaded.id))
      }
    }
  }
#endif

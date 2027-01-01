import ChatUI
import CoreModels
import DesignSystem
import Foundation
import RepositoryContracts

struct TodaySetRefSharingSource: Sendable {
  let studentID: UUID
  let plans: any StudentPlanRepository
  let logs: any StudentTrainingLogRepository
  let videoManager: VideoUploadManager
  let replay: (any StudentReplayVideoRepository)?
  let calendar: Calendar
  let now: @Sendable () -> Date

  init(
    studentID: UUID,
    plans: any StudentPlanRepository,
    logs: any StudentTrainingLogRepository,
    videoManager: VideoUploadManager,
    replay: (any StudentReplayVideoRepository)? = nil,
    calendar: Calendar = WorkoutDatePolicy.deviceCalendar,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.studentID = studentID
    self.plans = plans
    self.logs = logs
    self.videoManager = videoManager
    self.replay = replay
    self.calendar = calendar
    self.now = now
  }

  func sharingContext() -> SetRefSharingContext {
    SetRefSharingContext(selection: { try await loadSelection() })
  }

  func loadCandidates() async throws -> [SetRefShareCandidate] {
    try await loadSelection().candidates
  }

  // swiftlint:disable:next function_body_length
  private func loadSelection() async throws -> SetRefSelection {
    let plan = try await plans.fetchCurrentPlan(studentID: studentID)
    let day = plan.flatMap { StudentPlanSequence(days: $0.days).cursorDay }
    let dayRange = WorkoutDatePolicy.gymDayRange(containing: now(), calendar: calendar)
    let before = try await latestVideosBySetLogID()
    let snapshot: SharingLogs
    if let live = logs as? any SharingLogReader {
      snapshot = try await live.sharingLogs(studentID: studentID, range: dayRange)
    } else {
      snapshot = SharingLogs(rows: try await logs.fetchLogs(studentID: studentID, in: dayRange))
    }
    let dayLogs = snapshot.rows
    let recorded = snapshot.recorded(in: dayRange, calendar: calendar)
    guard let day else { return SetRefSelection(candidates: [], loggedIDs: recorded) }
    let exerciseByID = Dictionary(
      uniqueKeysWithValues: day.exercises.map { ($0.id, $0) }
    )
    let videoBySetLogID = try await latestVideosBySetLogID()
    let needsFallback = dayLogs.contains { !snapshot.known.contains($0.id) }
    let remote = needsFallback ? try await replay?.fetchVideos(studentID: studentID) ?? [] : []
    let pending = (Array(before.values) + Array(videoBySetLogID.values)).filter {
      $0.trainingDate == day.scheduledDate && $0.pendingDraftID != nil
    }

    let loggedCandidates: [SetRefShareCandidate] =
      dayLogs
      .filter {
        SetRefRecordedSetEligibility.isEligible(loggedSetID: $0.id)
          && exerciseByID[$0.planExerciseID] != nil
      }
      .sorted(by: recentCompletionOrder(exerciseByID: exerciseByID))
      .compactMap { log -> SetRefShareCandidate? in
        guard let exercise = exerciseByID[log.planExerciseID] else { return nil }
        let setNumber = SetIndexDisplay.number(forZeroBasedIndex: log.setIndex)
        let plannedTotal = exercise.prescribedSets.count
        let setTotal = plannedTotal >= setNumber ? plannedTotal : nil
        let source = SetRefSourceSnapshot(
          source: .logged,
          exerciseName: exercise.exercise.name,
          setNumber: setNumber,
          setTotal: setTotal,
          weightKg: log.weightKg.map(Self.decimalSource),
          reps: log.sharedReps(for: exercise.setType(at: log.setIndex, warmup: log.isWarmup)),
          repsMax: nil,
          rpe: log.rpe.map(Self.decimalSource),
          dayDate: Self.dayDate(day.date, calendar: calendar),
          setLogId: log.id,
          planSetId: nil
        )
        return SetRefShareCandidate(
          id: log.id,
          source: source,
          video: shareVideo(
            log: log, planned: exercise.prescribedSets.first { $0.setIndex == log.setIndex },
            local: videoBySetLogID[log.id], pending: pending,
            facts: (snapshot, remote)),
          exerciseID: exercise.id,
          isCatalogExercise: exercise.exercise.createdByCoachID == nil,
          exerciseOrder: exercise.sequenceIndex,
          weekCode: TrainingSequenceText.code(for: day, in: plan?.days ?? [])
        )
      }

    let loggedPlanSetIDs = Set(
      dayLogs.compactMap { log in
        exerciseByID[log.planExerciseID]?.prescribedSets
          .first(where: { $0.setIndex == log.setIndex })?
          .id
      }
    )
    let plannedCandidates: [SetRefShareCandidate] =
      day.exercises
      .sorted { lhs, rhs in
        lhs.sequenceIndex < rhs.sequenceIndex
      }
      .flatMap { exercise -> [SetRefShareCandidate] in
        exercise.prescribedSets
          .sorted { $0.setIndex < $1.setIndex }
          .compactMap { set -> SetRefShareCandidate? in
            guard !loggedPlanSetIDs.contains(set.id) else { return nil }
            return plannedCandidate(
              set,
              exercise: exercise,
              dayDate: Self.dayDate(day.date, calendar: calendar),
              pending: pending.filter { $0.pendingDraftID == set.id }.max {
                $0.recordedAt < $1.recordedAt
              }
            )
          }
      }

    let candidates = (loggedCandidates + plannedCandidates).map { candidate in
      SetRefShareCandidate(
        id: candidate.id, source: candidate.source, video: candidate.video,
        exerciseID: candidate.exerciseID,
        isCatalogExercise: candidate.isCatalogExercise, exerciseOrder: candidate.exerciseOrder,
        weekCode: TrainingSequenceText.code(for: day, in: plan?.days ?? []))
    }
    return SetRefSelection(candidates: candidates, loggedIDs: recorded, planDayID: day.id)
  }

  func shareVideo(
    log: StudentSetLog, planned: PrescribedSet?, local: VideoAttachment?,
    pending: [VideoAttachment], facts: (SharingLogs, [StudentVideo])
  ) -> SetRefShareVideo? {
    let (snapshot, remote) = facts
    let slot = VideoAttachment.SetSlot(planExerciseID: log.planExerciseID, setIndex: log.setIndex)
    if let next = pending.filter({
      $0.pendingDraftID == planned?.id || $0.pendingSetSlot == slot
    }).max(by: { $0.recordedAt < $1.recordedAt }) {
      return makeShareVideo(next)
    }
    if let local, local.status != .uploaded { return makeShareVideo(local) }
    if snapshot.known.contains(log.id) {
      if let local,
        snapshot.ready[log.id] != local.remoteAttachmentID || local.remoteAttachmentID == nil
      {
        return refreshConflict(log: log, expected: local.remoteAttachmentID)
      }
      return snapshot.ready[log.id].map { id in
        SetRefShareVideo(state: .ready) { .ready(videoID: id) }
      }
    }
    if case .remote(let id) = CompletedSetVideo.resolve(
      setLogID: log.id, videos: remote, local: local.map { [$0] } ?? [])
    {
      return SetRefShareVideo(state: .ready) { .ready(videoID: id) }
    }
    if let local { return makeShareVideo(local) }
    guard remote.count >= 100 else { return nil }
    return refreshConflict(log: log, expected: nil)
  }

  private func refreshConflict(log: StudentSetLog, expected: UUID?) -> SetRefShareVideo {
    SetRefShareVideo(state: .failed) {
      guard let live = logs as? any SharingLogReader,
        let latest = try? await live.sharingLogs(
          studentID: studentID,
          range: WorkoutDatePolicy.gymDayRange(containing: log.loggedAt, calendar: calendar)),
        let id = latest.ready[log.id], expected == nil || expected == id
      else { return nil }
      return .ready(videoID: id)
    }
  }

  private func plannedCandidate(
    _ set: PrescribedSet,
    exercise: StudentPlanExercise,
    dayDate: String, pending: VideoAttachment?
  ) -> SetRefShareCandidate? {
    let source = SetRefSourceSnapshot(
      source: .planned,
      exerciseName: exercise.exercise.name,
      setNumber: SetIndexDisplay.number(forZeroBasedIndex: set.setIndex),
      setTotal: exercise.prescribedSets.count,
      weightKg: set.weightKg.map(Self.decimalSource),
      reps: set.isFailure ? nil : set.reps,
      repsMax: set.isFailure ? nil : set.repsMax,
      rpe: set.rpe.map(Self.decimalSource),
      dayDate: dayDate,
      setLogId: nil,
      planSetId: set.id
    )
    guard (try? SetRefV1.normalizingSource(source)) != nil else {
      return nil
    }
    return SetRefShareCandidate(
      id: set.id, source: source,
      video: pending.map { pendingVideo($0, exercise: exercise, set: set, dayDate: dayDate) },
      exerciseID: exercise.id,
      isCatalogExercise: exercise.exercise.createdByCoachID == nil,
      exerciseOrder: exercise.sequenceIndex)
  }
}

extension TodaySetRefSharingSource {
  private func latestVideosBySetLogID() async throws -> [UUID: VideoAttachment] {
    var result: [UUID: VideoAttachment] = [:]
    let local = try await videoManager.repository.fetchAll(studentID: studentID)
    for attachment in local.sorted(by: { $0.recordedAt > $1.recordedAt })
    where result[attachment.setLogID] == nil {
      result[attachment.setLogID] = attachment
    }
    return result
  }

  private func makeShareVideo(_ attachment: VideoAttachment) -> SetRefShareVideo {
    SetRefShareVideo(
      state: Self.shareVideoState(attachment.status),
      resolve: { [videoManager, studentID, attachmentID = attachment.id] in
        await Self.resolveVideoSelection(
          manager: videoManager,
          studentID: studentID,
          attachmentID: attachmentID
        )
      }
    )
  }

  private func recentCompletionOrder(
    exerciseByID: [UUID: StudentPlanExercise]
  ) -> (StudentSetLog, StudentSetLog) -> Bool {
    { lhs, rhs in
      // BackendStudentTrainingLogRepository replaces the client timestamp with
      // the canonical `logged_at` returned by recordSet; cached/fetched logs
      // therefore compare the backend clock. In-memory tests preserve the
      // supplied fixture clock.
      if lhs.loggedAt != rhs.loggedAt {
        return lhs.loggedAt > rhs.loggedAt
      }
      let lhsSequence = exerciseByID[lhs.planExerciseID]?.sequenceIndex ?? .min
      let rhsSequence = exerciseByID[rhs.planExerciseID]?.sequenceIndex ?? .min
      if lhsSequence != rhsSequence {
        return lhsSequence > rhsSequence
      }
      return lhs.setIndex > rhs.setIndex
    }
  }

  static func resolveVideoSelection(
    manager: VideoUploadManager,
    studentID: UUID,
    attachmentID: UUID
  ) async -> SetRefVideoSelection? {
    if let current = await manager.attachments(studentID: studentID)
      .first(where: { $0.id == attachmentID }), current.status == .failed
    {
      if current.pendingDraftID != nil { return .needsTrainingRetry }
      await manager.retry(attachmentID: attachmentID)
    }
    // Subscribe before reading current state so a completion racing this
    // resolver is buffered rather than falling into the read→subscribe gap.
    let managerEvents = await manager.events()
    guard
      let attachment = await manager.attachments(studentID: studentID)
        .first(where: { $0.id == attachmentID })
    else {
      return nil
    }

    switch attachment.status {
    case .uploaded:
      guard let remoteID = attachment.remoteAttachmentID else { return nil }
      return .ready(videoID: remoteID)
    case .pending, .uploading:
      return .uploading(
        localAttachmentID: attachment.id,
        events: setRefEvents(
          managerEvents: managerEvents, manager: manager, studentID: studentID,
          attachmentID: attachment.id
        )
      )
    case .failed:
      return nil
    }
  }

  private static func setRefEvents(
    managerEvents: AsyncStream<VideoUploadEvent>, manager: VideoUploadManager, studentID: UUID,
    attachmentID: UUID
  ) -> AsyncStream<SetRefVideoUploadEvent> {
    let (stream, continuation) = AsyncStream.makeStream(
      of: SetRefVideoUploadEvent.self,
      bufferingPolicy: .bufferingNewest(8)
    )
    let task = Task {
      for await event in managerEvents {
        switch event {
        case .updated(let attachment, _)
        where attachment.id == attachmentID && attachment.status == .uploaded:
          if let remoteID = attachment.remoteAttachmentID {
            continuation.yield(
              .ready(localAttachmentID: attachmentID, videoID: remoteID)
            )
            continuation.finish()
            return
          }
        case .updated(let attachment, _)
        where attachment.id == attachmentID && attachment.status == .failed:
          continuation.yield(.failed(localAttachmentID: attachmentID))
          continuation.finish()
          return
        case .removed(_, let removedID) where removedID == attachmentID:
          // Binding replaces the temporary set key but keeps this same upload alive.
          if await manager.attachments(studentID: studentID).contains(where: {
            $0.id == attachmentID && $0.pendingDraftID == nil
          }) {
            continue
          }
          continuation.yield(.removed(localAttachmentID: attachmentID))
          continuation.finish()
          return
        default:
          continue
        }
      }
      continuation.finish()
    }
    continuation.onTermination = { _ in
      task.cancel()
    }
    return stream
  }

  static func shareVideoState(_ status: VideoAttachment.Status)
    -> SetRefShareVideo.State
  {
    switch status {
    case .pending, .uploading:
      .uploading
    case .uploaded:
      .ready
    case .failed:
      .failed
    }
  }

  static func decimalSource(_ value: Decimal) -> String {
    NSDecimalNumber(decimal: value).stringValue
  }

  static func dayDate(_ date: Date, calendar: Calendar) -> String {
    let components = calendar.dateComponents([.year, .month, .day], from: date)
    let year = components.year ?? 0
    let month = components.month ?? 0
    let day = components.day ?? 0
    return "\(padded(year, width: 4))-\(padded(month, width: 2))-\(padded(day, width: 2))"
  }

  fileprivate static func padded(_ value: Int, width: Int) -> String {
    let raw = String(value)
    return String(repeating: "0", count: max(0, width - raw.count)) + raw
  }
}

enum SetRefRecordedSetEligibility {
  static func isEligible(loggedSetID: UUID?) -> Bool {
    loggedSetID != nil
  }
}

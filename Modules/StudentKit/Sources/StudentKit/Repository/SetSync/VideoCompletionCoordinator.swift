import CoreModels
import Foundation
import Observation
import RepositoryContracts

/// Supplies live video conditions to the existing durable completion gate.
@Observable @MainActor final class VideoCompletionCoordinator {
  private weak var queue: SetSyncQueue?
  let videos: VideoUploadManager
  private let plans: any StudentPlanRepository
  private(set) var completed: [UUID: PlanDayCompletion] = [:]
  private(set) var revision = 0
  var isCurrentAccount: @MainActor () async -> Bool = { true }
  private var active = true
  private var generation = 0
  private var refreshTask: Task<Void, Never>?
  private var needsRefresh = false

  init(queue: SetSyncQueue, plans: any StudentPlanRepository, videos: VideoUploadManager) {
    self.queue = queue
    self.plans = plans
    self.videos = videos
  }

  func start() { active = true }

  func stop() {
    active = false
    generation += 1
  }

  func refresh() async {
    // An event arriving during an awaited read must get a fresh pass before the
    // background URLSession caller is allowed to acknowledge its OS token.
    needsRefresh = true
    if let refreshTask {
      await refreshTask.value
      return
    }
    let task = Task { [weak self] in
      guard let self else { return }
      while self.needsRefresh && self.active {
        self.needsRefresh = false
        await self.refreshWaitingDays()
      }
    }
    refreshTask = task
    await task.value
    refreshTask = nil
  }

  private func refreshWaitingDays() async {
    guard active, let queue, await isCurrentAccount() else { return }
    let generation = self.generation
    for dayID in queue.completionGate.pendingDays + queue.completionGate.notificationDays {
      guard active, generation == self.generation,
        let wait = queue.completionGate.videoWait(dayID: dayID)
      else { continue }
      do { try await refresh(dayID: dayID, wait: wait, queue: queue, generation: generation) } catch
      {
        if active, await isCurrentAccount(),
          UploadFailureClassification.classify(error, at: .complete) == .network
        {
          await videos.requestNetworkWake(for: queue.studentID, after: 60)
        }
      }
    }
  }

  private func refresh(
    dayID: UUID, wait: WorkoutCompletionGate.VideoWait,
    queue: SetSyncQueue, generation: Int
  ) async throws {
    let snapshot = try await dayVideos(wait.trainingDate, studentID: queue.studentID)
    guard active, generation == self.generation, await isCurrentAccount() else { return }
    if let result = queue.completionGate.completedResult(dayID: dayID) {
      try await notifyCompletion(result, wait: wait, queue: queue)
      return
    }
    let delivered = snapshot.delivered
    if wait.timeoutNotified {
      await videos.failureNotifier.cancelCompletionTimeout(
        destination: timeoutDestination(dayID: dayID, wait: wait))
      try queue.completionGate.resetCancelledTimeout(dayID: dayID)
    }
    guard active, generation == self.generation else { return }
    if let result = try await queue.completionGate.completeIfReady(
      dayID: dayID, setsSynced: queue.pendingCount(dayID: dayID) == 0,
      videosDelivered: delivered,
      complete: {
        try await self.complete(dayID: dayID, wait: wait, queue: queue, generation: generation)
      })
    {
      try await notifyCompletion(result, wait: wait, queue: queue)
    }
  }

  private func complete(
    dayID: UUID, wait: WorkoutCompletionGate.VideoWait,
    queue: SetSyncQueue, generation: Int
  ) async throws -> PlanDayCompletion {
    if queue.completionGate.fill(dayID: dayID) == nil,
      queue.completionGate.actualCompletionDate(dayID: dayID) == nil,
      let day = try await plans.fetchDay(studentID: queue.studentID, dayID: dayID),
      let date = day.completedAt
    {
      return PlanDayCompletion(
        id: dayID, dayID: dayID, studentID: queue.studentID,
        source: day.completionSource ?? "manual", completedAt: date)
    }
    // Both groups and videos may have changed while the plan read was suspended.
    let latest = try await dayVideos(wait.trainingDate, studentID: queue.studentID)
    guard active, generation == self.generation, await isCurrentAccount(),
      queue.pendingCount(dayID: dayID) == 0, latest.delivered
    else { throw CancellationError() }
    return try await plans.completeDay(
      id: dayID, studentID: queue.studentID,
      actualCompletionDate: queue.completionGate.actualCompletionDate(dayID: dayID),
      fill: queue.completionGate.fill(dayID: dayID))
  }

  private func notifyCompletion(
    _ result: PlanDayCompletion,
    wait: WorkoutCompletionGate.VideoWait, queue: SetSyncQueue
  ) async throws {
    let generation = self.generation
    let records = try await dayVideos(wait.trainingDate, studentID: queue.studentID).records
    guard active, await isCurrentAccount() else { return }
    await videos.failureNotifier.notifyWorkoutCompleted(
      count: records.count,
      destination: UploadFailureDestination(
        setLogID: records.first?.setLogID ?? result.dayID,
        trainingDate: wait.trainingDate))
    guard active, generation == self.generation, await isCurrentAccount() else { return }
    try queue.completionGate.forget(dayID: result.dayID)
    completed[result.dayID] = result
    revision += 1
  }

  func deferIfNeeded(dayID: UUID, trainingDate: Date, startedAt: Date) async throws -> Bool {
    guard active, let queue else { throw CancellationError() }
    let generation = self.generation
    let attachments = try await dayVideos(trainingDate, studentID: queue.studentID)
    guard active, generation == self.generation else { throw CancellationError() }
    guard !attachments.delivered else { return false }
    try queue.completionGate.waitForVideos(
      dayID: dayID, trainingDate: trainingDate, startedAt: startedAt)
    Task { await self.refresh() }
    return true
  }

  private func timeoutDestination(dayID: UUID, wait: WorkoutCompletionGate.VideoWait)
    -> UploadFailureDestination
  {
    UploadFailureDestination(setLogID: dayID, trainingDate: wait.trainingDate)
  }

  private func dayVideos(_ date: Date, studentID: UUID) async throws -> VideoDeliverySnapshot {
    try await videos.deliverySnapshot(studentID: studentID, trainingDate: date)
  }
}

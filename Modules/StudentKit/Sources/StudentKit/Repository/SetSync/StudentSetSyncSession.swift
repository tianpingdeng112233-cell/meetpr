import CoreModels
import Foundation
import Observation
import RepositoryContracts

@Observable @MainActor final class StudentSetSyncSession {
  private enum PendingAction {
    case logout(@MainActor () async -> Void)
    case unbind(@MainActor () async -> Void)
  }

  let queue: SetSyncQueue
  private var pendingAction: PendingAction?
  var showsLogout: Bool { pendingAction != nil }
  var isUnbinding: Bool {
    if case .unbind = pendingAction { return true }
    return false
  }
  private(set) var isUploadingForLogout = false
  private let plans: any StudentPlanRepository
  var onLogout: @MainActor () async -> Void
  private var logoutObserver: UUID?
  private var recovery: Task<Void, Never>?
  private var active = false
  private var retained = false
  private var exitUploads = 0
  private var videoEvents: Task<Void, Never>?

  init(
    queue: SetSyncQueue, plans: any StudentPlanRepository, videos: VideoUploadManager? = nil,
    onLogout: @escaping @MainActor () async -> Void
  ) {
    self.queue = queue
    self.plans = plans
    self.onLogout = onLogout
    if let videos {
      queue.videoCompletion = VideoCompletionCoordinator(queue: queue, plans: plans, videos: videos)
    }
  }

  static func live(
    studentID: UUID, plans: any StudentPlanRepository,
    logs: any StudentTrainingLogRepository, videos: VideoUploadManager?,
    onLogout: @escaping @MainActor () async -> Void
  ) throws -> StudentSetSyncSession {
    let sender = SetSyncSender(logs: logs, plans: plans, videos: videos)
    let queue = try SetSyncQueue(
      studentID: studentID, storage: FileSetSyncStorage(), send: sender.send)
    let session = StudentSetSyncSession(
      queue: queue, plans: plans, videos: videos, onLogout: onLogout)
    queue.completionGate.recoveryLogs = logs as? any StudentAddedLogRepository
    return session
  }

  func start(network: (any UploadNetworkMonitoring)? = nil) {
    retained = true
    activate(network: network)
  }

  private func activate(network: (any UploadNetworkMonitoring)?) {
    guard !active else {
      if let network { queue.start(network: network) }
      return
    }
    active = true
    queue.videoCompletion?.start()
    queue.start(network: network)
    recovery?.cancel()
    let restoredDays = queue.completionGate.pendingDays
    if let completion = queue.videoCompletion {
      videoEvents = Task { [weak completion] in
        guard let completion else { return }
        let events = await completion.videos.events()
        for await _ in events {
          guard !Task.isCancelled else { return }
          await completion.refresh()
        }
      }
    }
    recovery = Task { [weak self] in
      guard let self else { return }
      while self.active, !Task.isCancelled {
        await self.queue.videoCompletion?.refresh()
        await self.resumeRestoredCompletions(restoredDays)
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
      }
    }
  }

  private func resumeRestoredCompletions(_ restoredDays: [UUID]) async {
    for dayID in restoredDays where self.queue.completionGate.videoWait(dayID: dayID) == nil {
      guard self.active, !Task.isCancelled else { return }
      guard self.queue.completionGate.pendingDays.contains(dayID) else { continue }
      if await self.restoreVideoCondition(dayID: dayID) { continue }
      _ = try? await self.queue.completionGate.completeIfReady(
        dayID: dayID, setsSynced: self.queue.pendingCount(dayID: dayID) == 0,
        videosDelivered: true,
        complete: {
          if let result = try await self.queue.recoveredCompletion(dayID: dayID, plans: self.plans)
          {
            return result
          }
          guard self.active, !Task.isCancelled,
            self.queue.completionGate.canResume(dayID: dayID),
            self.queue.pendingCount(dayID: dayID) == 0
          else { throw CancellationError() }
          return try await self.plans.completeDay(
            id: dayID, studentID: self.queue.studentID,
            actualCompletionDate: self.queue.completionGate.actualCompletionDate(dayID: dayID),
            fill: self.queue.completionGate.fill(dayID: dayID))
        })
    }
  }

  private func restoreVideoCondition(dayID: UUID) async -> Bool {
    guard let videos = queue.videoCompletion else { return false }
    guard await videos.isCurrentAccount() else {
      stop()
      return true
    }
    do {
      guard let day = try await plans.fetchDay(studentID: queue.studentID, dayID: dayID) else {
        return true
      }
      guard day.completedAt == nil else { return false }
      return try await videos.deferIfNeeded(
        dayID: dayID, trainingDate: day.scheduledDate,
        startedAt: queue.completionGate.requestedAt(dayID: dayID))
    } catch { return true }
  }

  func stop() {
    retained = false
    active = false
    recovery?.cancel()
    recovery = nil
    cancelLogout()
    videoEvents?.cancel()
    videoEvents = nil
    queue.videoCompletion?.stop()
    queue.stop()
  }

  func uploadPending() async {
    exitUploads += 1
    activate(network: nil)
    queue.retryNow()
    await queue.worker?.value
    exitUploads -= 1
    if exitUploads == 0 && !retained && active { stop() }
  }

  // The host owns stop(). This callback can open a second, cancellable prompt.
  func requestLogout(perform logout: (@MainActor () async -> Void)? = nil) async {
    await request(.logout(logout ?? onLogout))
  }

  func requestUnbind(_ unbind: @escaping @MainActor () async -> Void) async {
    await request(.unbind(unbind))
  }

  private func request(_ action: PendingAction) async {
    if queue.pendingCount == 0 {
      await perform(action)
    } else {
      pendingAction = action
    }
  }

  func uploadThenLogout() {
    guard showsLogout, !isUploadingForLogout else { return }
    isUploadingForLogout = true
    let finishIfSynced: @MainActor () -> Void = { [weak self] in
      guard let self, self.isUploadingForLogout, self.queue.pendingCount == 0 else { return }
      Task { @MainActor [weak self] in await self?.finishAfterSync() }
    }
    logoutObserver = queue.observe(finishIfSynced)
    finishIfSynced()
    queue.start()
    queue.retryNow()
  }

  private func finishAfterSync() async {
    guard isUploadingForLogout, queue.pendingCount == 0, let pendingAction else { return }
    await perform(pendingAction)
  }

  func logOutNow() {
    // Capture the confirmed action before host teardown can clear it.
    guard case .logout(let logout) = pendingAction else { return }
    cancelLogout()
    Task { await logout() }
  }

  private func perform(_ action: PendingAction) async {
    switch action {
    case .logout(let logout):
      cancelLogout()
      await logout()
    case .unbind(let unbind):
      cancelLogout()
      await unbind()
    }
  }

  func cancelLogout() {
    pendingAction = nil
    isUploadingForLogout = false
    if let logoutObserver { queue.removeObserver(logoutObserver) }
    logoutObserver = nil
  }
}

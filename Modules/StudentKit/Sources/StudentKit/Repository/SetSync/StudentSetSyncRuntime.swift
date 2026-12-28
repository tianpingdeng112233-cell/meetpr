import Foundation

/// One account queue is shared by SwiftUI and URLSession's UI-less cold launch.
@MainActor final class StudentSetSyncRuntime {
  typealias Factory = @MainActor (UUID, VideoUploadManager) throws -> StudentSetSyncSession
  private let identity: @Sendable () async -> UUID?
  private let prepare: @Sendable () async -> Void
  private let hasActiveBinding: @Sendable (UUID) async -> Bool
  private var foregroundStudentID: UUID?
  private var unboundStudentID: UUID?
  private let factory: Factory
  private var current: StudentSetSyncSession?

  init(
    identity: @escaping @Sendable () async -> UUID?,
    prepare: @escaping @Sendable () async -> Void = {},
    hasActiveBinding: @escaping @Sendable (UUID) async -> Bool = { _ in true },
    factory: @escaping Factory
  ) {
    self.identity = identity
    self.prepare = prepare
    self.hasActiveBinding = hasActiveBinding
    self.factory = factory
  }

  func session(
    studentID: UUID, videos: VideoUploadManager,
    onLogout: (@MainActor () async -> Void)? = nil
  ) throws -> StudentSetSyncSession {
    if current?.queue.studentID != studentID {
      current?.stop()
      current = try factory(studentID, videos)
      current?.queue.videoCompletion?.isCurrentAccount = { [identity] in
        await identity() == studentID
      }
    }
    guard let current else { throw CancellationError() }
    if let onLogout, foregroundStudentID != studentID { current.onLogout = onLogout }
    return current
  }

  func foregroundStarted(studentID: UUID) {
    foregroundStudentID = studentID
    unboundStudentID = nil
  }

  func foregroundEnded(studentID: UUID) {
    if foregroundStudentID == studentID { foregroundStudentID = nil }
  }

  func suspendUnbound(studentID: UUID) {
    foregroundEnded(studentID: studentID)
    unboundStudentID = studentID
    if current?.queue.studentID == studentID { current?.stop() }
  }

  func recover(videos: VideoUploadManager) async {
    await prepare()
    guard let studentID = await identity() else {
      current?.stop()
      return
    }
    guard unboundStudentID != studentID else { return }
    do {
      let session = try session(studentID: studentID, videos: videos)
      if foregroundStudentID != studentID {
        // A UI-less wake may restore old sets after a coach has ended the binding.
        let queue = session.queue
        guard
          queue.pendingCount > 0 || !queue.completionGate.pendingDays.isEmpty
            || !queue.completionGate.notificationDays.isEmpty
        else {
          await videos.registerCompletionAccount(studentID)
          return
        }
        guard await hasActiveBinding(studentID) || foregroundStudentID == studentID else {
          session.stop()
          return
        }
      }
      guard current === session, unboundStudentID != studentID else { return }
      await videos.registerCompletionAccount(studentID)
      guard await identity() == studentID, current === session, unboundStudentID != studentID
      else { return }
      session.start(network: UploadNetworkMonitor())
      if await videos.service.isBackgroundWakeActive(), session.queue.pendingCount > 0 {
        await session.queue.flushNetworkWake()
      }
      await session.queue.videoCompletion?.refresh()
    } catch {
      // Leave the durable queue for the next authenticated wake.
    }
  }
}

extension SetSyncQueue {
  func flushNetworkWake() async {
    guard Self.drainingQueue != ObjectIdentifier(self) else { return }
    networkRestored()
    await worker?.value
  }
}

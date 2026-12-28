import Foundation
import Observation

/// Share the foreground queue when present. On the independent side open the
/// same account's persisted queue only when an exit action needs it.
@MainActor final class SelfExitCheck {
  private weak var store: SelfTrainStore?
  private let coached: StudentSetSyncSession?
  private let unreadable: Bool
  private let deferred: Int

  init(store: SelfTrainStore?, session: StudentSetSyncSession?, checkCoach: Bool = true) {
    self.store = store
    deferred = store?.deferredCount() ?? 0
    do {
      coached = checkCoach ? try session ?? store?.coachedSession?() : nil
      unreadable = false
    } catch {
      coached = nil
      unreadable = true
    }
  }

  var pendingCount: Int {
    let local = store?.needsSyncWarning == true ? store?.unsentSets ?? 1 : 0
    let queued = coached?.queue.pendingCount ?? 0
    let count = store?.loadedDetails == false ? max(local, deferred) : local
    return count + (unreadable ? 1 : queued)
  }

  func upload() async {
    if let coached, coached.queue.pendingCount > 0 {
      await coached.uploadPending()
    }
    if deferred > 0 { _ = await store?.loadDetails() }
    if store?.needsSyncWarning == true { await store?.flush() }
  }
}

@Observable @MainActor final class SelfExitWarning {
  let check: SelfExitCheck
  let perform: @MainActor () async -> Void
  var uploading = false

  init(check: SelfExitCheck, perform: @escaping @MainActor () async -> Void) {
    self.check = check
    self.perform = perform
  }
}

extension SelfTrainStore {
  func requestExit(
    session: StudentSetSyncSession? = nil, checkCoach: Bool = true,
    reminders: TrainingReminderServices? = nil, perform: @escaping @MainActor () async -> Void
  ) async {
    await finishEdits()
    guard exitWarning == nil, !stopped else { return }
    let check = SelfExitCheck(store: self, session: session, checkCoach: checkCoach)
    let warning = SelfExitWarning(check: check) {
      await (reminders ?? .live).scheduler.clear()
      await perform()
    }
    exitWarning = warning
    if check.pendingCount == 0 { await confirmExit(warning) }
  }

  func cancelExit() { exitWarning = nil }

  func confirmExit(_ warning: SelfExitWarning) async {
    guard !stopped, warning === exitWarning else { return }
    exitWarning = nil
    await warning.perform()
  }

  func uploadBeforeExit(_ warning: SelfExitWarning) async {
    guard warning === exitWarning, !warning.uploading else { return }
    warning.uploading = true
    await warning.check.upload()
    warning.uploading = false
    if warning.check.pendingCount == 0 { await confirmExit(warning) }
  }
}

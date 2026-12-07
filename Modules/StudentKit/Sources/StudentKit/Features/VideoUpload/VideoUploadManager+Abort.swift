import CoreModels
import Foundation
import Networking

extension VideoUploadManager {
  /// Persists cleanup intent before the local attachment forgets the remote
  /// identifier. If both queue persistence and the immediate abort fail, the
  /// caller retains the identifier and can try again later.
  @discardableResult
  func abandonRemoteSession(record: inout VideoAttachment) async -> Bool {
    guard let remoteID = record.remoteAttachmentID else {
      resetRemoteSession(on: &record)
      return true
    }
    do {
      try await cleanupStore.enqueue(remoteID)
      updateAbortDiagnostics {
        $0.track(remoteID, recordID: record.id, studentID: record.studentID)
      }
    } catch {
      do {
        try await abortSession(remoteID)
        resetRemoteSession(on: &record)
        return true
      } catch {
        return false
      }
    }
    do {
      try await abortSession(remoteID)
      await finishAbort(remoteID)
    } catch {
      let code = recordAbortFailure(error, remoteID: remoteID, known: record.transfer.reportedCodes)
      record.transfer.reportedCodes.insert(code)
      await requestNetworkWake(for: record.studentID, after: 60)
      scheduleAbortRetry()
    }
    resetRemoteSession(on: &record)
    return true
  }

  func flushPendingRemoteCleanups() async {
    let identifiers = (try? await cleanupStore.pendingAttachmentIDs()) ?? []
    loadAbortDiagnostics()
    var needsRetry = false
    for identifier in identifiers {
      if let owner = abortDiagnostics?.student(for: identifier),
        let waking = service as? any UploadRecoveryWaking,
        await !waking.isCurrentStudent(owner)
      {
        continue
      }
      do {
        try await abortSession(identifier)
        await finishAbort(identifier)
      } catch let error as APIError where Self.isRemoteCleanupTerminal(error) {
        await finishAbort(identifier)
      } catch {
        needsRetry = true
        _ = recordAbortFailure(error, remoteID: identifier)
        if let student = abortDiagnostics?.student(for: identifier) {
          await requestNetworkWake(for: student, after: 60)
        }
      }
    }
    if needsRetry { scheduleAbortRetry() }
    for id in abortDiagnostics?.idleRecordIDs ?? [] {
      do {
        let record = try await repository.fetch(id: id)
        if record == nil || record?.status == .uploaded {
          updateAbortDiagnostics { $0.forget(id) }
        }
      } catch { continue }
    }
  }

  private func finishAbort(_ id: UUID) async {
    do {
      try await cleanupStore.remove(id)
      updateAbortDiagnostics { $0.finish(id) }
    } catch { scheduleAbortRetry() }
  }

  private func recordAbortFailure(_ error: any Error, remoteID: UUID, known: Set<String> = [])
    -> String
  {
    let code = UploadFailureClassification.code(error, stage: .abort)
    var emit = false
    updateAbortDiagnostics { emit = $0.claim(code, remoteID: remoteID, alreadyReported: known) }
    if emit {
      exportDiagnostics.upload(code)
      #if DEBUG
        print("[122] abort \(remoteID) \(code)")
      #endif
    }
    return code
  }

  private func updateAbortDiagnostics(_ edit: (inout VideoAbortDiagnostics) -> Void) {
    loadAbortDiagnostics()
    guard var ledger = abortDiagnostics else { return }
    edit(&ledger)
    abortDiagnostics = ledger
    try? JSONEncoder().encode(ledger).write(to: abortDiagnosticsURL, options: .atomic)
  }

  private var abortDiagnosticsURL: URL { filesDirectory.appending(path: "abort-diagnostics.json") }

  private func loadAbortDiagnostics() {
    guard abortDiagnostics == nil else { return }
    abortDiagnostics =
      (try? JSONDecoder().decode(
        VideoAbortDiagnostics.self,
        from: Data(contentsOf: abortDiagnosticsURL))) ?? VideoAbortDiagnostics()
  }

  private func abortSession(_ id: UUID) async throws {
    #if DEBUG
      try faults.check(.abort, id: id)
      print("[122] abort \(id)")
    #endif
    try await service.abort(attachmentID: id)
  }

  private func scheduleAbortRetry() {
    guard abortRetry == nil else { return }
    abortRetry = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(60)) } catch { return }
      await self?.retryAborts()
    }
  }

  private func retryAborts() async {
    abortRetry = nil
    await flushPendingRemoteCleanups()
  }

  static func isRemoteCleanupTerminal(_ error: APIError) -> Bool {
    if case .httpStatus(let statusCode, let data) = error {
      if statusCode == 404 { return true }
      guard statusCode == 409,
        let status = (try? JSONDecoder().decode([String: String].self, from: data))?["status"]
      else { return false }
      return ["ready", "aborted", "failed"].contains(status)
    }
    return false
  }
}

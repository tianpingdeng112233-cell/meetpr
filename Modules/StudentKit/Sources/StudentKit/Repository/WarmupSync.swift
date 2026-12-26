import CoreModels
import Foundation
import Networking
import Observation
import RepositoryContracts

/// Warmup writes have no ordering dependency on sets or day completion.
/// Keep the receipt as well as the pending write: a stale projection (including
/// the v3 disk cache) can arrive even after a successful POST.
@MainActor @Observable final class WarmupSync {
  struct Slot: Codable, Hashable {
    let planID: UUID
    let week: Int
    let weekday: Int

    init(_ day: StudentPlanDay, planID: UUID) {
      self.planID = planID
      week = day.weekNumber
      weekday = day.dayOfWeek
    }
  }

  private struct Entry: Codable {
    let dayID: UUID
    let routine: PreTrainingWarmup
    let pending: Bool
  }

  let studentID: UUID
  private let plans: any StudentPlanRepository
  private let storage: any SetSyncStorage
  private var entries: [Slot: Entry] = [:]
  private var restored = false
  private var needsWrite = false
  @ObservationIgnored private(set) var worker: Task<Void, Never>?
  @ObservationIgnored private var wakeup: Task<Void, Never>?
  @ObservationIgnored private var listener: Task<Void, Never>?
  @ObservationIgnored var onRefresh: ((Slot, StudentPlanDay?) -> Void)?
  private var active = true
  private var retrySeconds = 2
  var pendingCount: Int { entries.values.count(where: \.pending) }

  init(
    studentID: UUID, plans: any StudentPlanRepository, storage: (any SetSyncStorage)? = nil
  ) {
    self.studentID = studentID
    self.plans = plans
    if let storage {
      self.storage = storage
    } else if plans is BackendStudentPlanRepository {
      self.storage = FileSetSyncStorage(
        directory: URL.documentsDirectory.appending(path: "warmup_sync"))
    } else {
      self.storage = MemorySetSyncStorage()
    }
    if storage != nil { restore() }
  }

  // A locked file is not an empty queue. Never replace an unreadable account file.
  private func restore() {
    guard !restored else { return }
    do {
      if let data = try storage.read(account: studentID, name: "warmups") {
        entries = try JSONDecoder().decode([Slot: Entry].self, from: data)
      }
      restored = true
    } catch {
      restored = false
    }
  }

  func routine(for day: StudentPlanDay, planID: UUID) -> PreTrainingWarmup? {
    if day.warmup?.doneAt != nil { return day.warmup }
    guard let entry = entries[Slot(day, planID: planID)],
      entry.dayID == day.id || day.warmup != nil
    else { return day.warmup }
    return entry.routine
  }

  @discardableResult
  func finish(_ day: StudentPlanDay, planID: UUID) -> Bool {
    restore()
    guard active, restored, var warmup = routine(for: day, planID: planID),
      warmup.doneAt == nil, !warmup.isEmpty
    else { return false }
    warmup.doneAt = .now
    let slot = Slot(day, planID: planID)
    var next = entries
    next[slot] = Entry(dayID: day.id, routine: warmup, pending: true)
    do {
      try persist(next)
    } catch {
      return false
    }
    entries = next
    retry()
    return true
  }

  func start(network: any UploadNetworkMonitoring) {
    active = true
    listener?.cancel()
    listener = Task { [weak self] in
      defer { withExtendedLifetime(network) {} }
      for await available in network.updates {
        guard !Task.isCancelled else { return }
        if available { self?.retry() }
      }
    }
    retry()
  }

  func stop() {
    active = false
    listener?.cancel()
    wakeup?.cancel()
    worker?.cancel()
    worker = nil
  }

  func retry() {
    guard active, worker == nil else { return }
    restore()
    if needsWrite { try? persist(entries) }
    guard restored, pendingCount > 0 else {
      if needsWrite || !restored { scheduleRetry() }
      return
    }
    wakeup?.cancel()
    worker = Task { [weak self] in
      guard let self else { return }
      var attempted = Set<Slot>()
      while let (slot, entry) = entries.first(where: {
        $0.value.pending && !attempted.contains($0.key)
      }) {
        guard !Task.isCancelled else { return }
        attempted.insert(slot)
        await send(entry, at: slot)
      }
      guard !Task.isCancelled else { return }
      worker = nil
      if pendingCount > 0 || needsWrite { scheduleRetry() } else { retrySeconds = 2 }
    }
  }

  private func scheduleRetry() {
    wakeup?.cancel()
    let delay = retrySeconds
    retrySeconds = min(retrySeconds * 2, 120)
    wakeup = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(delay)) } catch { return }
      self?.retry()
    }
  }

  private func persist(_ records: [Slot: Entry]) throws {
    let data = try JSONEncoder().encode(records)
    try storage.write(data, account: studentID, name: "warmups")
    needsWrite = false
  }

  private func save(_ entry: Entry?, at slot: Slot) {
    guard !Task.isCancelled else { return }
    entries[slot] = entry
    // The pending intent was durably recorded before POST. If persisting the
    // receipt fails, keep retrying the disk write. A replay is idempotent.
    do { try persist(entries) } catch { needsWrite = true }
  }

  private func send(_ entry: Entry, at slot: Slot) async {
    var target = entry
    // Bound each drain to one immediate redirect if the coach rebuilds twice.
    for attempt in 0...1 {
      do {
        try Task.checkCancellation()
        let result = try await plans.completeWarmup(id: target.dayID, studentID: studentID)
        try Task.checkCancellation()
        save(Entry(dayID: target.dayID, routine: result, pending: false), at: slot)
        return
      } catch APIError.httpStatus(let status, let data) {
        guard !Task.isCancelled else { return }
        let code = BackendErrorEnvelope.machineCode(from: APIError.httpStatus(status, data)) ?? ""
        if status == 409,
          ["WARMUP_NOT_AVAILABLE", "PLAN_NOT_ACTIVE", "PLAN_DAY_REST"].contains(code)
        {
          save(nil, at: slot)
          let fresh = try? await plans.freshWarmupPlan(id: slot.planID, studentID: studentID)
          guard !Task.isCancelled else { return }
          let day = fresh?.days.first { Slot($0, planID: slot.planID) == slot }
          onRefresh?(slot, day)
          return
        }
        guard attempt == 0, status == 404 || (status == 403 && code == "NOT_PLAN_STUDENT"),
          let replacement = await relocated(target, at: slot)
        else { return }
        target = replacement
      } catch {
        // Offline, throttled or expired session. Retry on the next wakeup.
        return
      }
    }
  }

  private func relocated(_ old: Entry, at slot: Slot) async -> Entry? {
    do {
      let plan = try await plans.freshWarmupPlan(id: slot.planID, studentID: studentID)
      try Task.checkCancellation()
      let replacement =
        plan?.cycleID == slot.planID
        ? plan?.days.first { Slot($0, planID: slot.planID) == slot } : nil
      defer { onRefresh?(slot, replacement) }
      guard let day = replacement, day.id != old.dayID,
        var warmup = day.warmup, !warmup.isEmpty
      else {
        save(nil, at: slot)
        return nil
      }
      let pending = warmup.doneAt == nil
      if pending { warmup.doneAt = old.routine.doneAt }
      let entry = Entry(dayID: day.id, routine: warmup, pending: pending)
      save(entry, at: slot)
      return pending ? entry : nil
    } catch APIError.httpStatus(let status, _) where status == 403 || status == 404 {
      guard !Task.isCancelled else { return nil }
      save(nil, at: slot)
      onRefresh?(slot, nil)
    } catch {
      // A failed read cannot tell us whether the day still exists.
    }
    return nil
  }
}

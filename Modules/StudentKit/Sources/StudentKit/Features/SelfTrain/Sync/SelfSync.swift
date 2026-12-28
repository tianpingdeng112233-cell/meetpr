import Foundation
import Networking

/// Exact snapshots refused by the server are parked only for this process.
/// A new revision, edited value or relaunch makes the write eligible again.
enum SelfWrite: Equatable {
  case mode(Int)
  case workout(UUID, Int)
  case day(UUID, SelfDayDTO?)
  case record(SelfPRDTO)
}

extension SelfTrainStore {
  func choose(_ mode: SelfModeDTO) async {
    cancelChatPush()
    if mode == .independent, !(await loadDetails()) { return }
    modeVersion += 1
    coachIntent = false
    guard
      await commit({
        $0.mode = mode
        $0.modePending = true
        $0.needsChoice = false
      })
    else { return }
    choice = false
    picker = nil
    showWorkout = false
    rewardID = nil
    schedule(immediate: true)
  }

  func schedule(immediate: Bool = false, delay: Int = 1) {
    guard !stopped else { return }
    scheduled?.cancel()
    if immediate && sending {
      scheduled = nil
      flushRequested = true
      return
    }
    scheduled = Task { [weak self] in
      if !immediate { try? await Task.sleep(for: .seconds(delay)) }
      guard !Task.isCancelled, let self else { return }
      self.scheduled = nil
      await self.flush()
    }
  }

  private var writes: [SelfWrite] {
    var items: [SelfWrite] = ledger.modePending ? [.mode(modeVersion)] : []
    items += ledger.dirty.map { .workout($0.key, $0.value) }
    for id in ledger.dirtyDays {
      items.append(.day(id, ledger.days.first { $0.id == id }))
    }
    for entry in ledger.entries where ledger.dirtyEntries.contains(entry.id) {
      items.append(.record(entry))
    }
    return items
  }

  var pending: Bool { ledger.modePending || ledger.hasPendingData }
  var retryable: Bool { writes.contains { !parked.contains($0) } }

  func flush() async {
    guard !stopped, pending, !storageError else { return }
    if sending {
      flushRequested = true
      return
    }
    scheduled?.cancel()
    scheduled = nil
    sending = true
    defer {
      sending = false
      if retryable && scheduled == nil && !storageError { schedule(delay: retry) }
    }
    repeat {
      flushRequested = false
      await sendBatch()
    } while flushRequested && retryable && !stopped && !storageError
  }

  private func sendBatch() async {
    let batch = writes
    parked.removeAll { !batch.contains($0) }
    for item in batch where !parked.contains(item) {
      guard !stopped else { return }
      do { try await send(item) } catch APIError.httpStatus(let code, _)
        where [400, 404, 422].contains(code)
      {
        parked.append(item)
      } catch APIError.httpStatus(409, let body) {
        struct Rejection: Decodable { let error: String }
        guard case .day(_, .some) = item,
          (try? JSONDecoder().decode(Rejection.self, from: body))?.error == "SELF_DAY_LIMIT"
        else {
          retry = min(60, retry * 2)
          return
        }
        parked.append(item)
      } catch {
        retry = min(60, retry * 2)
        return
      }
    }
    retry = 1
  }

  private func send(_ item: SelfWrite) async throws {
    switch item {
    case .mode(let version):
      if version == modeVersion { try await sendMode() }
    case .workout(let id, let revision):
      try await sendWorkout(id: id, revision: revision)
    case .day(let id, let day):
      guard ledger.days.first(where: { $0.id == id }) == day else { return }
      if day != nil || ledger.deletedDays?.contains(id) == true {
        try await api.saveSelfDay(id: id, day: day, token: token())
      }
      await commit {
        profileWrites += 1
        guard $0.days.first(where: { $0.id == id }) == day else { return }
        $0.dirtyDays.remove(id)
        $0.deletedDays?.remove(id)
      }
    case .record(let entry):
      guard ledger.entries.contains(entry) else { return }
      try await api.saveSelfPR(entry, token: token())
      await commit {
        profileWrites += 1
        if $0.entries.contains(entry) { $0.dirtyEntries.remove(entry.id) }
      }
    }
  }

  private func sendMode() async throws {
    let version = modeVersion
    let mode = ledger.mode
    let snapshot = profileWrites
    do {
      let profile = try await api.setTrainingMode(mode, token: token())
      guard modeVersion == version, !stopped else { return }
      await commit {
        guard version == modeVersion else { return }
        $0.modePending = false
        if loadedDetails {
          $0.apply(profile, includeProgress: snapshot == profileWrites)
        } else {
          $0.available = true
        }
      }
      if version == modeVersion && mode == .independent && refreshVersion != version {
        await pullHistory()
      }
    } catch APIError.httpStatus(404, _) {
      if version == modeVersion { await unsupported(version: version) }
    }
  }

  private func unsupported(version: Int) async {
    await transact {
      guard version == modeVersion else { return false }
      choice = false
      $0.available = false
      $0.modePending = false
      $0.mode = .coached
      return true
    }
  }

  private func sendWorkout(id: UUID, revision: Int, rebasing: Bool = false) async throws {
    guard ledger.dirty[id] == revision else { return }
    let body = ledger.workout(id)?.payload
    guard body != nil || ledger.deletions[id] == revision else {
      await commit { $0.recoverMissingBody(id, revision: revision) }
      return
    }
    let remote = try await api.saveSelfWorkout(
      id: id, revision: revision, body: body, token: token())
    guard !stopped, ledger.dirty[id] == revision else { return }
    guard let remote else {
      await commit { $0.acknowledge(id, revision: revision) }
      return
    }
    await commit { if $0.dirty[id] == revision { $0.merge(remote, conflict: true) } }
    if !rebasing, let next = ledger.dirty[id] {
      try await sendWorkout(id: id, revision: next, rebasing: true)
    }
  }

  private var enteringIndependentMode: Bool {
    ledger.mode != .independent || ledger.modePending
  }

  func applyProfile(_ profile: SelfProfileDTO, version: Int, writes: Int) async -> Bool {
    if profile.trainingMode == .independent && !coachIntent, !(await loadDetails()) { return false }
    guard version == modeVersion else { return false }
    let saved = await commit {
      guard version == modeVersion else { return }
      if loadedDetails {
        $0.apply(profile, includeProgress: writes == profileWrites)
      } else {
        $0.available = true
        $0.needsChoice = profile.needsChoice
      }
    }
    return saved && version == modeVersion
  }

  private func prepareForRefresh(launch: Bool, foreground: Bool, now: Date) async -> Bool {
    let lifecycle = launch || foreground
    if unreadable || ledger.mode == .independent || (lifecycle && ledger.needsRecovery == true) {
      guard await loadDetails() else { return false }
    }
    if lifecycle {
      await finishEdits()
      if !pendingVideos.isEmpty { await commit { _ in } }
      await closeIfNeeded(at: now)
    }
    return true
  }

  func refresh(foreground: Bool = false, launch: Bool = false, now: Date = .now) async {
    guard !stopped, await prepareForRefresh(launch: launch, foreground: foreground, now: now) else {
      return
    }
    guard refreshVersion == nil else { return }
    refreshVersion = modeVersion
    defer { refreshVersion = nil }
    let entering = enteringIndependentMode
    await flush()
    guard !ledger.modePending else { return }
    let version = modeVersion
    do {
      let snapshot = profileWrites
      let profile = try await api.selfProfile(token: token())
      guard !stopped, version == modeVersion else { return }
      guard await applyProfile(profile, version: version, writes: snapshot) else { return }
      let invited = coachIntent
      coachIntent = false
      choice = profile.needsChoice && !invited
      if invited && (profile.needsChoice || profile.trainingMode != .coached) {
        await choose(.coached)
      } else if ledger.mode == .independent {
        await pullHistory(foreground: foreground && !entering, now: now)
      }
    } catch APIError.httpStatus(404, _) {
      if version == modeVersion { await unsupported(version: version) }
    } catch {}
  }

  func loadCatalog() async {
    guard !loadingCatalog, !stopped else { return }
    loadingCatalog = true
    defer { loadingCatalog = false }
    if let catalog = try? await api.exercises(accessToken: token()).exercises {
      await commit { state in for exercise in catalog { state.catalog[exercise.id] = exercise } }
    }
  }

  func pullHistory(foreground: Bool = false, now: Date = .now) async {
    guard !pulling, !stopped else { return }
    pulling = true
    defer { pulling = false }
    await loadCatalog()
    if !foreground || now.timeIntervalSince(lastFullPull ?? .distantPast) >= 600 {
      lastFullPull = now
      let tomorrow = SelfClock.offset(SelfClock.key(now), by: 1)
      if let rows = try? await api.selfHistory(student: student, through: tomorrow, token: token())
      {
        let history = SelfWorkout.coachedHistory(rows).sorted { $0.day > $1.day }
        await commit { $0.coached = history }
      }
    }
    while !stopped && !Task.isCancelled {
      let cursor = ledger.cursor
      guard let page = try? await api.selfPage(after: cursor, token: token()) else { return }
      guard
        await commit({ state in
          for item in page.workouts { state.merge(item) }
          state.cursor = page.next
        }), page.hasMore, page.next > cursor
      else { break }
    }
  }
}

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
  func choose(_ mode: SelfModeDTO) {
    modeVersion += 1
    coachIntent = false
    guard
      commit({
        $0.mode = mode
        $0.modePending = true
        $0.needsChoice = false
      })
    else { return }
    choice = false
    showWorkout = false
    rewardID = nil
    schedule(immediate: true)
  }

  func goToCoach() {
    coachIntent = true
    if ledger.mode != .coached || choice { choose(.coached) }
  }

  func schedule(immediate: Bool = false, delay: Int = 1) {
    guard !stopped else { return }
    scheduled?.cancel()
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

  var retryable: Bool { writes.contains { !parked.contains($0) } }

  func flush() async {
    guard !sending, !stopped, pending, !storageError else { return }
    scheduled?.cancel()
    scheduled = nil
    sending = true
    defer {
      sending = false
      if retryable && scheduled == nil && !storageError { schedule(delay: retry) }
    }
    let batch = writes
    parked.removeAll { !batch.contains($0) }
    for item in batch where !parked.contains(item) {
      guard !stopped else { return }
      do { try await send(item) } catch APIError.httpStatus(let code, _)
        where [400, 404, 422].contains(code)
      {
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
      try await api.saveSelfDay(id: id, day: day, token: token())
      if ledger.days.first(where: { $0.id == id }) == day { commit { $0.dirtyDays.remove(id) } }
    case .record(let entry):
      guard ledger.entries.contains(entry) else { return }
      try await api.saveSelfPR(entry, token: token())
      if ledger.entries.contains(entry) { commit { $0.dirtyEntries.remove(entry.id) } }
    }
  }

  private func sendMode() async throws {
    let version = modeVersion
    let mode = ledger.mode
    do {
      let profile = try await api.setTrainingMode(mode, token: token())
      guard modeVersion == version, !stopped else { return }
      commit {
        $0.modePending = false
        $0.apply(profile)
      }
      if mode == .independent && !refreshing { await pullHistory() }
    } catch APIError.httpStatus(404, _) {
      if version == modeVersion { unsupported() }
    }
  }

  private func unsupported() {
    choice = false
    commit {
      $0.available = false
      $0.modePending = false
      $0.mode = .coached
    }
  }

  private func sendWorkout(id: UUID, revision: Int, rebasing: Bool = false) async throws {
    guard ledger.dirty[id] == revision else { return }
    let remote = try await api.saveSelfWorkout(
      id: id, revision: revision,
      body: ledger.workouts[id]?.payload, token: token())
    guard !stopped, ledger.dirty[id] == revision else { return }
    guard let remote else {
      commit { $0.dirty[id] = nil }
      return
    }
    commit { $0.merge(remote, conflict: true) }
    if !rebasing, let next = ledger.dirty[id] {
      try await sendWorkout(id: id, revision: next, rebasing: true)
    }
  }

  func refresh() async {
    guard !stopped, !refreshing else { return }
    refreshing = true
    defer { refreshing = false }
    closeIfNeeded()
    if pending { await flush() }
    guard !ledger.modePending else { return }
    let version = modeVersion
    do {
      let profile = try await api.selfProfile(token: token())
      guard !stopped, version == modeVersion else { return }
      commit { $0.apply(profile) }
      let invited = coachIntent
      coachIntent = false
      choice = profile.needsChoice && !invited
      if invited && (profile.needsChoice || ledger.mode != .coached) {
        choose(.coached)
      } else if ledger.mode == .independent {
        await pullHistory()
      }
    } catch APIError.httpStatus(404, _) {
      if version == modeVersion { unsupported() }
    } catch {}
  }

  func pullHistory() async {
    guard !pulling, !stopped else { return }
    pulling = true
    defer { pulling = false }
    if let catalog = try? await api.exercises(accessToken: token()).exercises {
      commit { state in for exercise in catalog { state.catalog[exercise.id] = exercise } }
    }
    let tomorrow = SelfClock.offset(SelfClock.key(.now), by: 1)
    if let rows = try? await api.selfHistory(student: student, through: tomorrow, token: token()) {
      let history = SelfWorkout.coachedHistory(rows)
      commit { $0.coached = history }
    }
    while !stopped && !Task.isCancelled {
      let cursor = ledger.cursor
      guard let page = try? await api.selfPage(after: cursor, token: token()) else { return }
      guard
        commit({ state in
          for item in page.workouts { state.merge(item) }
          state.cursor = page.next
        }), page.hasMore, page.next > cursor
      else { break }
    }
    closeIfNeeded()
  }
}

import Foundation
import Observation
import RepositoryContracts

protocol UpdateNotesRepository: Sendable {
  func seenUpdateNumber(studentID: UUID) async throws -> Int
  func markUpdateSeen(_ number: Int, studentID: UUID) async throws
  func hasTraining(studentID: UUID, before today: String) async throws -> Bool
}

/// Retain checks across tab rebuilds. A successful new login gets a separate launch.
@MainActor
final class UpdateLaunch {
  static var shared = UpdateLaunch()
  var consumed = false
  var newAccounts: Set<UUID> = []
  var blocksPlan = false
  var defersPhoneBinding = false

  func privacyPresented() {
    consumed = true
    blocksPlan = true
  }

  func backgrounded() { defersPhoneBinding = true }
  var checks: [UUID: Task<Bool, Never>] = [:]
}

@MainActor @Observable
final class UpdateNotesSession {
  private let studentID: UUID
  private let repository: (any UpdateNotesRepository)?
  private let defaults: UserDefaults
  private let launch: UpdateLaunch
  private let demo: Bool
  private let demoSeenUpdate: Int
  var phone: PhoneAccount?
  private(set) var checked = false
  var blocksPlan: Bool { launch.blocksPlan && phone != nil && phone?.status != .disabled }
  var phoneReady: Bool { checked && phone?.canPrompt == true }

  private(set) var ready = false
  private(set) var pages: [UpdateNote] = []
  var isPresented: Bool { !pages.isEmpty }

  convenience init(studentID: UUID, plans: any StudentPlanRepository) {
    self.init(
      studentID: studentID, repository: plans as? any UpdateNotesRepository,
      defaults: .standard, launch: .shared,
      demo: (plans as? InMemoryStudentPlanRepository)?.showsUpdateNotes == true,
      demoSeenUpdate: (plans as? InMemoryStudentPlanRepository)?.demoSeenUpdate ?? 0)
  }

  init(
    studentID: UUID, repository: (any UpdateNotesRepository)?, defaults: UserDefaults,
    launch: UpdateLaunch, demo: Bool = false, demoSeenUpdate: Int = 0
  ) {
    self.studentID = studentID
    self.repository = repository
    self.defaults = defaults
    self.launch = launch
    self.demo = demo
    self.demoSeenUpdate = demoSeenUpdate
  }

  private var confirmedKey: String { "meetpr.updates.confirmed.\(studentID)" }
  private var pendingKey: String { "meetpr.updates.pending.\(studentID)" }
  private var seen: Int {
    demo
      ? demoSeenUpdate
      : max(defaults.integer(forKey: confirmedKey), defaults.integer(forKey: pendingKey))
  }

  func prepare(storage: (any SetSyncStorage)? = nil, selfTrain: SelfTrainStore? = nil) async {
    defer { checked = true }
    if demo {
      ready = true
      return
    }
    guard let repository else { return }
    if launch.checks[studentID] == nil {
      launch.checks[studentID] = Task {
        await check(repository, storage: storage, selfTrain: selfTrain)
      }
    }
    ready = await launch.checks[studentID]?.value == true
  }

  private func check(
    _ repository: any UpdateNotesRepository, storage: (any SetSyncStorage)?,
    selfTrain: SelfTrainStore?
  ) async -> Bool {
    await sendPending()
    guard let latest = UpdateNote.manifest.map(\.number).max(), latest > seen else { return false }
    do {
      let remote = try await repository.seenUpdateNumber(studentID: studentID)
      confirm(remote)
      guard latest > seen else { return false }
      let today = SelfClock.day(.now)
      // Snapshot pending records before the server read. Startup sync can drain both queues.
      let local = try await hasPendingTraining(
        storage: storage, selfTrain: selfTrain, before: today)
      if try await repository.hasTraining(studentID: studentID, before: today) || local {
        return true
      }
      // First-time users should never need to catch up on older releases.
      launch.newAccounts.insert(studentID)
      await acknowledgeEligible(daySkipEnabled: false)
      return true
    } catch {
      // An incomplete response cannot distinguish a new account from an existing one.
    }
    return false
  }

  private func hasPendingTraining(
    storage: (any SetSyncStorage)?, selfTrain: SelfTrainStore?, before today: String
  ) async throws -> Bool {
    if let data = try storage?.read(account: studentID, name: "sets") {
      let records = try JSONDecoder().decode([PendingSetRecord].self, from: data)
      var latest: [PendingSetRecord] = []
      for record in records.reversed() where record.studentID == studentID && record.isPending {
        guard !latest.contains(where: { $0.sameSlot(as: record) }) else { continue }
        if !record.deleting, !record.rejected, record.loggedDate < today { return true }
        latest.append(record)
      }
    }
    guard let selfTrain else { return false }
    guard selfTrain.student == studentID, !selfTrain.unreadable else { throw CancellationError() }
    if selfTrain.ledger.needsRecovery == true, !selfTrain.loadedDetails {
      guard await selfTrain.loadDetails() else { throw CancellationError() }
    }
    let ledger = selfTrain.ledger
    return ledger.dirty.keys.contains { id in
      guard let workout = ledger.workout(id) else { return false }
      return workout.day < today && !workout.checked.isEmpty
    } || (ledger.active.map { $0.day < today && !$0.checked.isEmpty } ?? false)
  }

  private func acknowledgeEligible(daySkipEnabled: Bool) async {
    let audience = UpdateAudienceState(
      coached: true, bound: true, hasHistory: true, daySkipEnabled: daySkipEnabled)
    guard
      let number = UpdateNote.manifest.filter({ audience.matches($0.audience) })
        .map(\.number).max(), number > seen
    else { return }
    defaults.set(number, forKey: pendingKey)
    await sendPending()
  }

  func dismiss() { pages = [] }

  func consider(
    eligible: Bool, bound: Bool, planPresented: Bool, planReserved: Bool = false,
    coached: Bool = true, daySkipEnabled: Bool = false, phone: PhoneAccount? = nil
  ) {
    if planPresented { launch.consumed = true }
    // Runs on every exit, so new accounts that skip the notes can still link a phone.
    defer {
      considerPhone(
        eligible: eligible && coached && !planPresented, reserved: planReserved,
        account: phone ?? self.phone)
    }
    if ready, launch.newAccounts.contains(studentID) {
      if daySkipEnabled && bound && coached {
        Task { await acknowledgeEligible(daySkipEnabled: true) }
      }
      return
    }
    if !daySkipEnabled && pages.contains(where: { $0.audience == .daySkip }) { pages = [] }
    guard eligible, coached, bound || demo, !planPresented, !planReserved || demo else {
      pages = []
      return
    }
    guard ready, !launch.consumed else { return }
    let student = UpdateAudienceState(
      coached: coached, bound: bound || demo, hasHistory: true, daySkipEnabled: daySkipEnabled)
    pages = UpdateNote.unread(UpdateNote.manifest, through: seen, for: student)
    if isPresented {
      launch.consumed = true
      if let phone = self.phone, phone.status != .disabled { launch.blocksPlan = true }
    }
  }

  func considerPhone(eligible: Bool, reserved: Bool = false, account: PhoneAccount?) {
    guard let account, account.dialog == nil,
      PhonePrompt.allowed(
        eligible: eligible && !launch.defersPhoneBinding, consumed: launch.consumed,
        reserved: reserved && !account.demo, checkedUpdates: checked,
        needsPhone: account.canPrompt)
    else { return }
    launch.consumed = true
    launch.blocksPlan = true
    account.dialog = .bind
  }

  func acknowledge() async {
    guard let number = pages.map(\.number).max() else { return }
    pages = []
    guard !demo, number > seen else { return }
    defaults.set(number, forKey: pendingKey)
    await sendPending()
  }

  private func sendPending() async {
    let number = defaults.integer(forKey: pendingKey)
    guard let repository, number > 0 else { return }
    do {
      try await repository.markUpdateSeen(number, studentID: studentID)
      confirm(number)
    } catch {
      // Includes 400 on older servers. The pending number is already read on this device.
    }
  }

  private func confirm(_ number: Int) {
    if number > defaults.integer(forKey: confirmedKey) {
      defaults.set(number, forKey: confirmedKey)
    }
    if number >= defaults.integer(forKey: pendingKey) { defaults.removeObject(forKey: pendingKey) }
  }
}

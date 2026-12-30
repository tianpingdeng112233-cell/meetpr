import CoreModels
import DesignSystem
import Networking
import RepositoryContracts
import SwiftUI

@MainActor public protocol StudentPushRouting: AnyObject {
  var pendingTap: PushRouteIntent? { get }
  var pendingRouteRevision: Int { get }
  func consumePendingRoute(_ route: PushRouteIntent)
}

@MainActor public struct SelfTrainGate<Coached: View>: View {
  @Environment(\.scenePhase) private var phase
  @Binding private var invitation: Bool
  @Environment(PhoneAccount.self) private var phone: PhoneAccount?
  @State private var updates: UpdateNotesSession
  @State private var holder: SelfTrainHolder
  private var store: SelfTrainStore? { holder.store }
  @State private var openedCoach = false
  @State private var wasBackgrounded = false
  @Environment(\.submitStudentAppFeedback) private var feedback
  private let demo: Bool
  private let videos: VideoUploadServices?
  private let push: (any StudentPushRouting)?
  private let chat: (any ChatRepository)?
  private let user: User
  private let services: SelfProfileServices
  private let logs: any StudentTrainingLogRepository
  private let plans: any StudentPlanRepository
  private let coached: (@escaping @MainActor () async -> Void) -> Coached
  private let onLogout: @MainActor () async -> Void

  public init(
    user: User, session: any SessionStateReader, plans: any StudentPlanRepository,
    logs: any StudentTrainingLogRepository, onboarding: any OnboardingRepository,
    account: any AccountRepository, withdraw: @escaping @MainActor () async -> Void,
    controller: any RestTimerActivityControlling,
    demo: Bool, seed: SelfTrainSeed? = nil, videos: VideoUploadServices?,
    chat: (any ChatRepository)? = nil,
    invitation: Binding<Bool>, push: (any StudentPushRouting)?,
    onLogout: @escaping @MainActor () async -> Void,
    @ViewBuilder coached: @escaping (@escaping @MainActor () async -> Void) -> Coached
  ) {
    _updates = State(initialValue: UpdateNotesSession(studentID: user.id, plans: plans))
    self.demo = demo
    self.videos = videos
    self.user = user
    self.plans = plans
    self.logs = logs
    self.services = SelfProfileServices(
      onboarding: onboarding, account: account, withdraw: withdraw)
    self.onLogout = onLogout
    self.coached = coached
    self._invitation = invitation
    self.push = push
    self.chat = chat
    _holder = State(
      initialValue: SelfTrainHolder {
        let root = URL.documentsDirectory.appending(path: "self-train")
        if demo, let seed {
          return seed.store(student: user.id, root: root, controller: controller)
        }
        guard !demo else { return nil }
        return SelfTrainStore(
          launching: user.id, file: root.appending(path: user.id.uuidString + "-live"),
          api: .shared, controller: controller,
          token: {
            let token = try await session.accessToken()
            guard try await session.currentUser().id == user.id else { throw APIError.authInvalid }
            return token
          })
      })
  }

  public var body: some View {
    Group {
      if let store {
        ZStack {
          SelfCoachLayer(store: store, opened: $openedCoach) {
            let root = coached { await store.requestExit(checkCoach: false, perform: onLogout) }
              .environment(updates)
              .environment(phone)
            #if os(iOS)
              SelfCoachHost(store: store, content: root)
            #else
              root
            #endif
          }
          if store.choice {
            SelfChoice(store: store)
          } else if store.ledger.mode == .independent && !store.loadedDetails {
            ProgressView()
          } else if store.ledger.mode == .independent {
            SelfShell(
              store: store, user: user, plans: plans, logs: logs, services: services,
              logout: { await store.requestExit(perform: onLogout) }
            )
            .environment(updates)
          }
        }
        .environment(store)
        .environment(\.submitStudentAppFeedback, demo ? { @Sendable _ in } : feedback)
        .task {
          store.stopped = false
          store.coachedSession = makeCoachedSession
          store.onAccountDeleted = { [onLogout] in
            await TrainingReminderServices.live.scheduler.clear()
            await onLogout()
          }
          let invited = invitation
          invitation = false
          await store.launch(invited: invited)
        }
        .onChange(of: invitation) { _, value in
          if value {
            store.enqueue { await store.goToCoach() }
            invitation = false
          }
        }
        .onChange(of: PendingUploadFailure.shared.target) {
          store.enqueue { await store.routeUploadFailure(.shared) }
        }
        // Inbox verification must never hold up local recovery or the edit queue.
        .task(id: push?.pendingRouteRevision) {
          guard let push else { return }
          await store.routePush(push) { [chat] id in
            guard let chat else { return false }
            return try await chat.fetchConversations().contains { $0.id == id }
          }
        }
        .task(id: store.waitingChatRevision) {
          guard store.waitingChatRevision != nil else { return }
          await store.monitorChatRecovery(UploadNetworkMonitor())
        }
        .onChange(of: phase) { _, value in
          if value == .active { Task { await store.retryChatPush() } }
          if value == .active && wasBackgrounded {
            wasBackgrounded = false
            Task { await store.refresh(foreground: true) }
          }
          if value == .background {
            wasBackgrounded = true
            Task {
              await store.finishEdits()
              await store.flush()
            }
          }
          store.setRingsForeground(value == .active)
        }
        .onChange(of: store.choice ? nil : store.ledger.mode, initial: true) {
          store.restoreVisibleRing()
        }
        .onChange(of: store.restState, initial: true) { _, _ in store.syncRing() }
        .onChange(of: store.ring.model.endsAt) { _, end in
          let trigger = store.ringTrigger
          store.enqueue { await store.persistRing(end, for: trigger) }
        }
        .onDisappear {
          store.stop()
        }
        .overlay {
          if store.storageError || (store.coachVisible && store.toast == selfText("storage.failed"))
          {
            Text(selfText("storage.failed")).padding().background(.regularMaterial)
              .allowsHitTesting(false)
          }
        }
        .task(id: store.ledger.mode) {
          if store.ledger.mode == .independent {
            await TrainingReminderBootstrap.reconcile(studentID: user.id, services: .live)
          }
        }
        .allowsHitTesting(store.exitWarning == nil)
        .overlay {
          if let warning = store.exitWarning {
            SetSyncLogoutDialog(
              count: warning.check.pendingCount, isUnbinding: false, isUploading: warning.uploading,
              upload: { Task { await store.uploadBeforeExit(warning) } },
              logout: { Task { await store.confirmExit(warning) } },
              cancel: store.cancelExit)
          }
        }
      } else {
        coached(onLogout).environment(updates)
      }
    }
    .task {
      updates.phone = phone
      await updates.prepare(storage: FileSetSyncStorage(), selfTrain: store)
    }
  }

  private func makeCoachedSession() throws -> StudentSetSyncSession {
    if let videos, let runtime = videos.completionRuntime {
      return try runtime.session(studentID: user.id, videos: videos.manager)
    }
    return try StudentSetSyncSession.live(
      studentID: user.id, plans: plans, logs: logs, videos: videos?.manager, onLogout: onLogout)
  }
}

struct SelfRingTrigger: Equatable {
  let setID: UUID
  let checkedAt: Date
}

extension SelfTrainStore {
  func launch(invited: Bool) async {
    if invited || PendingUploadFailure.shared.claim(for: student) {
      await goToCoach()
    }
    await refresh(launch: true)
  }

  var unsentSets: Int {
    max(1, ledger.dirty.keys.reduce(0) { $0 + (ledger.workout($1)?.checked.count ?? 0) })
  }

  func configureRing() {
    ring.configure(student: student, preferences: UserDefaultsRestTimerSettingsStore())
  }

  func registerCoachRing(_ session: RestRingSession) {
    guard session !== ring else { return }
    session.reminders = ring.reminders
    ring.reminders.coached = session
  }

  func setRingsForeground(_ active: Bool) {
    if ring.model.phase != .idle { ring.setForeground(active) }
    ring.reminders.coached?.setForeground(active)
  }

  func restoreVisibleRing() {
    guard !choice else { return }
    if coachVisible {
      ring.reminders.coached?.reclaimReminders()
    } else {
      configureRing()
      syncRing()
      if ring.reminders.current !== ring { ring.reclaimReminders() }
    }
  }

  var restState: SelfRest? {
    guard active?.pausedAt == nil else { return nil }
    return active?.rest
  }

  private var currentTrigger: SelfRingTrigger? {
    guard let rest = restState,
      let tick = active?.checked.first(where: { $0.id == rest.setID })?.completed
    else { return nil }
    return SelfRingTrigger(setID: rest.setID, checkedAt: tick)
  }

  func syncRing() {
    // An adjusted deadline is an output of this timer. Replaying its disk
    // acknowledgement would overwrite a subsequent adjustment or stop.
    let trigger = currentTrigger
    guard trigger != ringTrigger else { return }
    if ledger.mode != .independent && ringTrigger == nil && trigger != nil { return }
    ringTrigger = trigger
    guard let rest = restState, rest.end > .now,
      let move = active?.exercises.first(where: { $0.sets.contains(where: { $0.id == rest.setID }) }
      )
    else {
      if ring.model.phase != .idle { ring.end() }
      return
    }
    guard ring.model.endsAt != rest.end || ring.model.triggeringSetID != rest.setID else { return }
    ring.restoreCountdown(
      end: rest.end, seconds: rest.seconds, exercise: ledger.label(move.id), setID: rest.setID)
  }

  func persistRing(_ end: Date?, for trigger: SelfRingTrigger?) async {
    guard let trigger else { return }
    if end == nil, let rest = restState, rest.end <= .now {
      // Expiry is local clock maintenance, not an edit to the workout or its outbox.
      await transact { state in
        guard trigger == currentTrigger, rest == restState else { return false }
        state.active?.rest = nil
        return true
      }
      return
    }
    await update { workout in
      guard workout.pausedAt == nil, trigger == currentTrigger,
        let rest = workout.rest, end != rest.end
      else { return }
      if let end { workout.rest?.end = end } else { workout.rest = nil }
    }
  }
}

/// SwiftUI may recreate the gate for any account update. Read its file once per identity.
@MainActor private final class SelfTrainHolder {
  private let make: () -> SelfTrainStore?
  lazy var store = make()

  init(_ make: @escaping () -> SelfTrainStore?) { self.make = make }
}

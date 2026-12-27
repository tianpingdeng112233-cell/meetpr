import CoreModels
import DesignSystem
import Networking
import RepositoryContracts
import SwiftUI

@MainActor public struct SelfTrainGate<Coached: View>: View {
  @Environment(\.scenePhase) private var phase
  @Binding private var invitation: Bool
  @State private var holder: SelfTrainHolder
  private var store: SelfTrainStore? { holder.store }
  @State private var wasBackgrounded = false
  @State private var confirmLogout = false
  @State private var uploading = false
  @State private var coachedQueue: StudentSetSyncSession?
  @Environment(\.submitStudentAppFeedback) private var feedback
  private let demo: Bool
  private let videos: VideoUploadServices?
  private let push: PushRouteIntent?
  private let pendingInvite: Bool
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
    demo: Bool, videos: VideoUploadServices?,
    invitation: Binding<Bool>, pendingInvite: Bool, push: PushRouteIntent?,
    onLogout: @escaping @MainActor () async -> Void,
    @ViewBuilder coached: @escaping (@escaping @MainActor () async -> Void) -> Coached
  ) {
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
    self.pendingInvite = pendingInvite
    self.push = push
    _holder = State(
      initialValue: SelfTrainHolder {
        let persona = demo ? SelfDemo.launch(ProcessInfo.processInfo.arguments) : nil
        guard !demo || persona != nil else { return nil }
        let file = URL.documentsDirectory.appending(path: "self-train")
          .appending(path: user.id.uuidString + "-" + (persona?.rawValue ?? "live"))
        return SelfTrainStore(
          student: user.id, file: file, api: .shared, controller: controller, persona: persona,
          token: {
            if demo { return "demo" }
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
          if store.choice {
            SelfChoice(store: store)
          } else if store.ledger.mode == .independent {
            SelfShell(
              store: store, user: user, plans: plans, logs: logs, services: services,
              logout: checkCoachedQueue)
          } else {
            coached(requestLogout)
          }
        }
        .environment(store)
        .environment(\.submitStudentAppFeedback, demo ? { @Sendable _ in } : feedback)
        .task {
          store.stopped = false
          store.onAccountDeleted = onLogout
          if pendingInvite || invitation || push != nil
            || PendingUploadFailure.shared.claim(for: store.student)
          {
            store.goToCoach()
            invitation = false
          }
          await store.refresh(launch: true)
        }
        .onChange(of: invitation) { _, value in
          if value {
            store.goToCoach()
            invitation = false
          }
        }
        .onChange(of: PendingUploadFailure.shared.target) {
          store.routeUploadFailure(.shared)
        }
        .onChange(of: push) { _, route in if route != nil { store.goToCoach() } }
        .onChange(of: phase) { _, value in
          if value == .active && wasBackgrounded {
            wasBackgrounded = false
            Task { await store.refresh(foreground: true) }
          }
          if value == .background {
            wasBackgrounded = true
            Task { await store.flush() }
          }
          if store.ring.model.phase != .idle { store.ring.setForeground(value == .active) }
        }
        .onChange(of: store.ledger.mode, initial: true) { _, mode in
          if mode == .independent { store.configureRing() }
        }
        .onChange(of: store.restState, initial: true) { _, _ in store.syncRing() }
        .onChange(of: store.ring.model.endsAt) { _, end in store.persistRing(end) }
        .onDisappear {
          coachedQueue?.stop()
          store.stop()
        }
        .overlay {
          if store.storageError {
            Text(StudentStrings.localized(.setSyncFailedBody)).padding().background(
              .regularMaterial)
          }
        }
        .allowsHitTesting(!confirmLogout && coachedQueue?.showsLogout != true)
        .overlay {
          if let coachedQueue, coachedQueue.showsLogout {
            SetSyncLogoutDialog(session: coachedQueue)
          } else if confirmLogout {
            SetSyncLogoutDialog(
              count: store.unsentSets, isUnbinding: false, isUploading: uploading,
              upload: {
                uploading = true
                Task {
                  await store.flush()
                  if store.storageError || (!store.retryable && store.pending) { uploading = false }
                  finishLogoutIfReady()
                }
              },
              logout: { Task { await onLogout() } },
              cancel: {
                confirmLogout = false
                uploading = false
              })
          }
        }
        .onChange(of: coachedQueue?.showsLogout) { _, showing in
          if showing == false {
            coachedQueue?.stop()
            coachedQueue = nil
          }
        }
        .onChange(of: store.pending) { _, _ in finishLogoutIfReady() }
      } else {
        coached(onLogout)
      }
    }
  }

  private func checkCoachedQueue() async {
    do {
      let queue: StudentSetSyncSession
      if let videos, let runtime = videos.completionRuntime {
        queue = try runtime.session(
          studentID: user.id, videos: videos.manager, onLogout: requestLogout)
      } else {
        queue = try StudentSetSyncSession.live(
          studentID: user.id, plans: plans, logs: logs, videos: videos?.manager,
          onLogout: requestLogout)
      }
      coachedQueue = queue
      await queue.requestLogout()
    } catch {
      store?.notify(StudentStrings.localized(.setSyncFailedBody))
    }
  }

  private func finishLogoutIfReady() {
    guard uploading, store?.pending == false, store?.needsSyncWarning == false else { return }
    uploading = false
    Task { await onLogout() }
  }

  private func requestLogout() async {
    if store?.needsSyncWarning == true { confirmLogout = true } else { await onLogout() }
  }
}

extension SelfTrainStore {
  var unsentSets: Int {
    max(1, ledger.dirty.keys.reduce(0) { $0 + (ledger.workout($1)?.checked.count ?? 0) })
  }

  var restState: SelfRest? {
    guard active?.pausedAt == nil, ledger.mode == .independent else { return nil }
    return active?.rest
  }

  func syncRing() {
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

  func persistRing(_ end: Date?) {
    guard let rest = restState, end != rest.end else { return }
    update { workout in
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

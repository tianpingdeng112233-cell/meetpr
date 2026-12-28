import CoreModels
import Foundation
import Observation

/// One tap, scoped to the store's account. Identical conversation IDs can be tapped twice.
@MainActor @Observable final class SelfChatPush {
  let pending: any StudentPushRouting
  let revision: Int
  let conversation: UUID
  let verify: @MainActor (UUID) async throws -> Bool
  var waiting = false
  var verified = false
  var checking = false

  init(
    _ pending: any StudentPushRouting, conversation: UUID,
    verify: @escaping @MainActor (UUID) async throws -> Bool
  ) {
    self.pending = pending
    revision = pending.pendingRouteRevision
    self.conversation = conversation
    self.verify = verify
  }

  var route: PushRouteIntent { .chatMessage(conversationID: conversation) }
  var current: Bool {
    pending.pendingRouteRevision == revision && pending.pendingTap == route
  }
}

extension SelfTrainStore {
  func cameraDismissed() async {
    cameraPresented = false
    guard let tap = cameraPush else { return }
    cameraPush = nil
    guard !stopped, tap.revision == tap.pending.pendingRouteRevision else { return }
    await openCoach(for: tap.pending)
  }

  private func openCoach(for pending: any StudentPushRouting) async {
    guard let route = pending.pendingTap else { return }
    if cameraPresented {
      cameraPush = (pending, pending.pendingRouteRevision)
      return
    }
    // BindGate owns the welcome decision. Other routes continue to the coached tab.
    if case .bindAccepted = route { pending.consumePendingRoute(route) }
    await goToCoach()
  }

  func routePush(
    _ pending: any StudentPushRouting,
    verifyChat: @escaping @MainActor (UUID) async throws -> Bool = { _ in false }
  ) async {
    guard let route = pending.pendingTap, !stopped, !Task.isCancelled else { return }
    chatPush = nil
    cameraPush = nil
    switch route {
    case .planShifted(let id, _), .planShiftUndone(let id, _), .planUpdated(let id, _),
      .planPublished(let id, _):
      guard id == student else {
        pending.consumePendingRoute(route)
        return
      }
      await openCoach(for: pending)
    case .bindAccepted(let id):
      if let id, id != student {
        pending.consumePendingRoute(route)
        return
      }
      await openCoach(for: pending)
    case .chatMessage(let id):
      let tap = SelfChatPush(pending, conversation: id, verify: verifyChat)
      chatPush = tap
      await checkChat(tap)
    default: return
    }
  }

  func visibleRoute(_ route: PushRouteIntent?) -> PushRouteIntent? {
    guard coachVisible else { return nil }
    if case .chatMessage = route {
      guard let tap = chatPush, tap.verified, tap.current, tap.route == route else { return nil }
    }
    return route
  }

  var verifiedChatRevision: Int? {
    guard coachVisible, let tap = chatPush, tap.verified, tap.current else { return nil }
    return tap.revision
  }

  func retryFailedBindingForChat(_ gate: BindGateViewModel) async {
    guard gate.state == .failed, verifiedChatRevision != nil else { return }
    await gate.load()
  }

  func cancelChatPush() {
    guard let tap = chatPush, !tap.verified else { return }
    chatPush = nil
    if tap.current { tap.pending.consumePendingRoute(tap.route) }
  }

  var waitingChatRevision: Int? {
    guard let tap = chatPush, tap.waiting, tap.current else { return nil }
    return tap.revision
  }

  func monitorChatRecovery(_ monitor: any UploadNetworkMonitoring) async {
    defer { withExtendedLifetime(monitor) {} }
    for await online in monitor.updates where online {
      guard !Task.isCancelled, waitingChatRevision != nil else { return }
      await retryChatPush()
    }
  }

  func retryChatPush() async {
    guard let tap = chatPush, tap.waiting, tap.current, !stopped else { return }
    await checkChat(tap)
  }

  private func checkChat(_ tap: SelfChatPush) async {
    guard !tap.checking else { return }
    tap.checking = true
    defer { tap.checking = false }
    let matches: Bool
    do {
      matches = try await tap.verify(tap.conversation)
    } catch {
      // A failed fetch says nothing about ownership. Retain this tap for recovery.
      tap.waiting = true
      return
    }
    guard !stopped, !Task.isCancelled, chatPush === tap, tap.current else { return }
    guard matches else {
      cancelChatPush()
      return
    }
    tap.verified = true
    tap.waiting = false
    await openCoach(for: tap.pending)
  }
}

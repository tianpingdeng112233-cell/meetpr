import CoreModels
import Foundation
import Networking
import Observation
import RepositoryContracts

@MainActor
extension ConversationViewModel {
  public func load() async {
    guard !isLoading else {
      return
    }
    isLoading = true
    defer {
      isLoading = false
      if realtimeRefreshPending && !Task.isCancelled { scheduleRealtimeRefresh() }
    }
    do {
      let query = try ChatMessageQuery.latest(limit: pageLimit)
      let page = try await repository.fetchMessages(in: conversationID, query: query)
      mergeLatestPage(page)
      hasMoreHistory = page.hasMore
      error = nil
      didFinishInitialLoad = true
      needsMessageRefresh = false
      bindingInvalidationReported = false
      await markReadIfNeeded(from: page.messages)
    } catch {
      handleRefreshFailure(error)
    }
  }

  public func loadOlder() async {
    guard !isLoadingOlder, hasMoreHistory, let firstSequence = messages.first?.seq else {
      return
    }
    isLoadingOlder = true
    defer { isLoadingOlder = false }
    do {
      let query = try ChatMessageQuery.before(seq: firstSequence, limit: pageLimit)
      let page = try await repository.fetchMessages(in: conversationID, query: query)
      merge(page.messages, obtainedAt: now())
      updateOtherLastRead(page.otherLastRead)
      hasMoreHistory = page.hasMore
      synchronizeOutbox()
      error = nil
      bindingInvalidationReported = false
    } catch {
      handle(error)
    }
  }

  public func pollUntilCancelled() async {
    guard !isPolling else {
      return
    }
    isPolling = true
    let ownerID = UUID()
    pollingOwnerID = ownerID
    if realtimeRefreshPending { scheduleRealtimeRefresh() }
    startPollingWorkerIfNeeded()

    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        if Task.isCancelled || pollingOwnerID != ownerID {
          continuation.resume()
        } else {
          pollingLifetimeContinuation = continuation
        }
      }
    } onCancel: {
      Task { @MainActor [weak self] in
        self?.finishPolling(ownerID: ownerID)
      }
    }
    finishPolling(ownerID: ownerID)
  }

  public func pollOnce() async {
    do {
      try await pollTick()
      try Task.checkCancellation()
      needsMessageRefresh = false
      error = nil
      bindingInvalidationReported = false
    } catch {
      if !Task.isCancelled { handleRefreshFailure(error) }
    }
  }

  public func attachRealtime(
    events: AsyncStream<RealtimeEvent>,
    state: AsyncStream<RealtimeConnectionState>
  ) {
    realtimeEventTask?.cancel()
    realtimeStateTask?.cancel()
    realtimeRefreshTask?.cancel()
    realtimeRefreshPending = false

    // `guard let self else return` (not `self?`) so a deallocated view model
    // terminates the iteration, which releases the router continuation via
    // its onTermination hook instead of holding it for the session lifetime.
    realtimeEventTask = Task { @MainActor [weak self] in
      for await event in events {
        guard let self else { return }
        self.handleRealtime(event)
      }
    }
    realtimeStateTask = Task { @MainActor [weak self] in
      for await state in state {
        guard let self else { return }
        self.handleRealtime(state)
      }
    }
  }

  public func detachRealtime() {
    realtimeEventTask?.cancel()
    realtimeStateTask?.cancel()
    realtimeRefreshTask?.cancel()
    realtimeEventTask = nil
    realtimeStateTask = nil
    realtimeRefreshTask = nil
    realtimeRefreshPending = false
    // Without realtime this conversation is back on the polling contract; an
    // active view must regain its 3s fallback instead of losing both paths.
    isRealtimeConnected = false
    startPollingWorkerIfNeeded()
  }

  func synchronizeOutbox() {
    let items = sendCoordinator.outbox(in: conversationID)
    for item in items {
      guard case .confirmed(let message) = item.state else {
        continue
      }
      merge([message], obtainedAt: now())
      sendCoordinator.acknowledgeConfirmed(
        in: conversationID,
        clientID: item.clientID
      )
    }
    sendCoordinator.reconcile(in: conversationID, with: messages)
  }

  func observeOutbox() {
    withObservationTracking {
      _ = sendCoordinator.outbox(in: conversationID)
    } onChange: { [weak self] in
      Task { @MainActor [weak self] in
        guard let self else {
          return
        }
        self.synchronizeOutbox()
        self.observeOutbox()
      }
    }
  }

  func handle(_ error: any Error) {
    guard !error.isChatTaskCancellation else {
      return
    }
    self.error = error
    if error as? ChatRepositoryError == .bindRequired, !bindingInvalidationReported {
      bindingInvalidationReported = true
      sendCoordinator.reportBindingInvalidation()
    }
  }

  // Realtime delivers pointers, not message bodies. A failed HTTP fetch needs
  // another attempt even if the socket stays up and no new event arrives.
  private func handleRefreshFailure(_ error: any Error) {
    handle(error)
    switch error {
    case APIError.httpStatus(let status, _):
      needsMessageRefresh = status == 408 || (500...599).contains(status)
    case is APIError, is ChatRepositoryError, is SessionStateReaderError, is DecodingError,
      is ChatQueryValidationError:
      needsMessageRefresh = false
    default:
      needsMessageRefresh = true
    }
    startPollingWorkerIfNeeded()
  }

  private func startPollingWorkerIfNeeded() {
    guard isPolling, !isRealtimeConnected || needsMessageRefresh, pollingWorker == nil else {
      return
    }
    pollingGeneration &+= 1
    let generation = pollingGeneration
    pollingWorker = Task { @MainActor [weak self] in
      await self?.runPollingWorker(generation: generation)
    }
  }

  private func suspendPollingWorker() {
    pollingGeneration &+= 1
    pollingWorker?.cancel()
    pollingWorker = nil
  }

  private func finishPolling(ownerID: UUID) {
    guard pollingOwnerID == ownerID else { return }
    pollingOwnerID = nil
    isPolling = false
    suspendPollingWorker()
    let continuation = pollingLifetimeContinuation
    pollingLifetimeContinuation = nil
    continuation?.resume()
  }

  private func runPollingWorker(generation: UInt64) async {
    defer {
      if generation == pollingGeneration {
        pollingWorker = nil
      }
    }
    while !Task.isCancelled, generation == pollingGeneration {
      do { try await waitForPoll() } catch { return }
      guard !Task.isCancelled, generation == pollingGeneration else { return }
      if isRealtimeConnected {
        if needsMessageRefresh && !isLoading && realtimeRefreshTask == nil {
          scheduleRealtimeRefresh()
        }
        return
      }
      // A cancelled request does not end the visible conversation's lifetime.
      if !isLoading { await pollOnce() }
    }
  }

  private func handleRealtime(_ state: RealtimeConnectionState) {
    switch state {
    case .connected:
      guard !isRealtimeConnected else { return }
      isRealtimeConnected = true
      suspendPollingWorker()
      // A reconnect before the first fallback tick can otherwise miss a message.
      if isLoading || didFinishInitialLoad || needsMessageRefresh {
        if isPolling {
          scheduleRealtimeRefresh()
        } else {
          realtimeRefreshPending = true
        }
      }
    case .disconnected:
      isRealtimeConnected = false
      startPollingWorkerIfNeeded()
    }
  }

  private func handleRealtime(_ event: RealtimeEvent) {
    switch event {
    case .hello:
      break
    case .chatMessage(let conversationID, _, _):
      guard conversationID == self.conversationID else { return }
      scheduleRealtimeRefresh()
    case .chatRead(let conversationID, let userID, let lastReadSeq):
      guard conversationID == self.conversationID, userID != currentUserID else { return }
      guard lastReadSeq > (otherLastRead?.seq ?? 0) else { return }
      if let message = messages.first(where: { $0.seq == lastReadSeq }) {
        updateOtherLastRead(ChatCursor(messageID: message.id, seq: lastReadSeq))
      } else {
        scheduleRealtimeRefresh()
      }
    }
  }

  private func scheduleRealtimeRefresh() {
    if isLoading || realtimeRefreshTask != nil {
      realtimeRefreshPending = true
      return
    }
    realtimeRefreshTask = Task { @MainActor [weak self] in
      guard let self else { return }
      repeat {
        realtimeRefreshPending = false
        await pollOnce()
      } while realtimeRefreshPending && !Task.isCancelled && !isLoading
      realtimeRefreshTask = nil
    }
  }

  private func pollTick() async throws {
    var query: ChatMessageQuery
    let isBootstrappingFromLatest = lastFetchedSequence == nil
    if let lastFetchedSequence {
      query = try .after(seq: lastFetchedSequence, limit: pageLimit)
    } else {
      query = try .latest(limit: pageLimit)
    }

    var incomingMessages: [ChatMessage] = []
    while true {
      let previousMaximum = lastFetchedSequence
      let page = try await repository.fetchMessages(in: conversationID, query: query)
      try Task.checkCancellation()
      incomingMessages.append(contentsOf: page.messages)
      mergeLatestPage(page)

      if isBootstrappingFromLatest {
        // On a latest page `hasMore` means older history exists — the opposite
        // direction from this loop. Record it so loadOlder stays available (an
        // initial load that failed would otherwise leave history unpageable),
        // and let the next tick poll forward from the max seq just learned.
        hasMoreHistory = page.hasMore
        break
      }

      guard page.hasMore, let nextSequence = lastFetchedSequence,
        nextSequence > (previousMaximum ?? 0)
      else {
        break
      }
      query = try .after(seq: nextSequence, limit: pageLimit)
    }
    didFinishInitialLoad = true
    await markReadIfNeeded(from: incomingMessages)
  }

  func merge(_ incoming: [ChatMessage], obtainedAt: Date) {
    var bySequence = Dictionary(uniqueKeysWithValues: messages.map { ($0.seq, $0) })
    for message in incoming
    where message.conversationID == conversationID && !removedMessageIDs.contains(message.id) {
      let existing = bySequence[message.seq]
      if existing?.isRemoved == true && !message.isRemoved { continue }
      if message.isRemoved {
        selectedReportItems.removeAll { $0.kind == .message && $0.id == message.id }
      }
      bySequence[message.seq] = message
      if message.kind == .image, message.imageURL != nil,
        existing?.imageURL != message.imageURL || imageURLObtainedAt[message.id] == nil
      {
        imageURLObtainedAt[message.id] = obtainedAt
      }
      if message.hasChatVideo, message.videoURL != nil,
        existing?.videoURL != message.videoURL || videoURLObtainedAt[message.id] == nil
      {
        videoURLObtainedAt[message.id] = obtainedAt
      }
    }
    messages = bySequence.values.sorted { $0.seq < $1.seq }
    sendCoordinator.reconcile(in: conversationID, with: incoming)
  }

  func updateOtherLastRead(_ cursor: ChatCursor?) {
    guard let cursor, cursor.seq >= (otherLastRead?.seq ?? 0) else {
      return
    }
    otherLastRead = cursor
  }

  /// A timeline that finished loading offscreen can acknowledge its cached page when revealed.
  public func markLoadedMessagesRead() async {
    await markReadIfNeeded(from: messages)
  }

  private func markReadIfNeeded(from incoming: [ChatMessage]) async {
    guard isReadingActive, reportStep != .reason, !Task.isCancelled,
      let target =
        incoming
        .filter({ $0.senderID != currentUserID })
        .max(by: { $0.seq < $1.seq }),
      target.seq > latestRequestedReadSequence
    else {
      return
    }

    latestRequestedReadSequence = target.seq
    readRequest &+= 1
    let request = readRequest
    do {
      let readState = try await repository.markRead(
        in: conversationID,
        upTo: target.id
      )
      guard
        request == readRequest,
        readState.myLastRead.seq >= latestAppliedReadSequence
      else {
        return
      }
      latestAppliedReadSequence = readState.myLastRead.seq
      latestRequestedReadSequence = max(
        latestRequestedReadSequence,
        readState.myLastRead.seq
      )
      inbox?.apply(readState, for: conversationID)
    } catch {
      guard request == readRequest else {
        return
      }
      latestRequestedReadSequence = latestAppliedReadSequence
      handle(error)
    }
  }
}

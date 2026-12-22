import CoreModels
import Foundation
import Networking
import RepositoryContracts
import Testing

@testable import ChatUI

@Suite @MainActor struct ChatRealtimeTests {
  private let currentUserID = chatTestUUID(1)
  private let otherUserID = chatTestUUID(2)
  private let conversationID = chatTestUUID(66)

  @Test func routerBroadcastsOneSourceEventToIndependentSubscribers() async {
    let eventSource = TestStreamSource<RealtimeEvent>()
    let stateSource = TestStreamSource<RealtimeConnectionState>()
    let router = ChatRealtimeRouter(events: eventSource.stream, state: stateSource.stream)
    let first = router.subscribe()
    let second = router.subscribe()
    let firstRecorder = RealtimeEventRecorder(stream: first.events)
    let secondRecorder = RealtimeEventRecorder(stream: second.events)
    let event = RealtimeEvent.chatMessage(
      conversationID: conversationID,
      seq: 1,
      senderID: otherUserID
    )

    eventSource.yield(event)

    #expect(await chatEventually { await firstRecorder.events == [event] })
    #expect(await chatEventually { await secondRecorder.events == [event] })
    router.stop()
  }

  @Test func inboxSuspendsPollingWhileConnectedAndRestoresItWhenDisconnected() async {
    let repository = TestChatRepository()
    let sleeper = ManualChatSleeper()
    let eventSource = TestStreamSource<RealtimeEvent>()
    let stateSource = TestStreamSource<RealtimeConnectionState>()
    let viewModel = ChatInboxViewModel(
      repository: repository,
      currentUserID: currentUserID,
      sleep: { duration in try await sleeper.sleep(for: duration) }
    )
    viewModel.attachRealtime(events: eventSource.stream, state: stateSource.stream)
    stateSource.yield(.connected)
    #expect(await chatEventually { viewModel.isRealtimeConnected })

    viewModel.startPolling()
    for _ in 0..<20 { await Task.yield() }
    #expect(await sleeper.sleepCount == 0)

    eventSource.yield(
      .chatMessage(conversationID: conversationID, seq: 1, senderID: otherUserID)
    )
    #expect(await chatEventually { await repository.fetchConversationCount == 1 })

    stateSource.yield(.disconnected)
    #expect(await chatEventually { await sleeper.waiterCount() == 1 })
    #expect(await sleeper.sleepCount == 1)
    viewModel.stopPolling()
  }

  @Test func conversationFiltersEventsAndCoalescesDenseRefreshes() async {
    let repository = TestChatRepository()
    let eventSource = TestStreamSource<RealtimeEvent>()
    let stateSource = TestStreamSource<RealtimeConnectionState>()
    let viewModel = makeConversation(repository: repository)
    viewModel.attachRealtime(events: eventSource.stream, state: stateSource.stream)
    stateSource.yield(.connected)
    #expect(await chatEventually { viewModel.isRealtimeConnected })

    eventSource.yield(
      .chatMessage(conversationID: chatTestUUID(65), seq: 1, senderID: otherUserID)
    )
    for _ in 0..<20 { await Task.yield() }
    #expect(await repository.queries.isEmpty)

    await repository.suspendNextFetch()
    for sequence in 1...3 {
      eventSource.yield(
        .chatMessage(
          conversationID: conversationID,
          seq: sequence,
          senderID: otherUserID
        )
      )
    }
    #expect(await chatEventually { await repository.hasPendingFetch() })
    #expect(await repository.queries.count == 1)

    await repository.resolvePendingFetch(
      with: ChatMessagePage(messages: [], otherLastRead: nil, hasMore: false)
    )
    #expect(await chatEventually { await repository.queries.count == 2 })
    #expect(await repository.queries.allSatisfy { $0.mode == .latest })
  }

  @Test func conversationConnectedStateSuspendsThreeSecondPolling() async {
    let repository = TestChatRepository()
    let sleeper = ManualChatSleeper()
    let eventSource = TestStreamSource<RealtimeEvent>()
    let stateSource = TestStreamSource<RealtimeConnectionState>()
    let viewModel = makeConversation(repository: repository, sleeper: sleeper)
    viewModel.attachRealtime(events: eventSource.stream, state: stateSource.stream)
    stateSource.yield(.connected)
    #expect(await chatEventually { viewModel.isRealtimeConnected })

    let polling = Task { @MainActor in await viewModel.pollUntilCancelled() }
    for _ in 0..<20 { await Task.yield() }
    #expect(await sleeper.sleepCount == 0)

    stateSource.yield(.disconnected)
    #expect(await chatEventually { await sleeper.waiterCount() == 1 })
    #expect(await sleeper.sleepCount == 1)
    polling.cancel()
    await polling.value
  }

  @Test func chatReadAdvancesReceiptWithoutGoingBackwards() async {
    let repository = TestChatRepository()
    let message = chatTestMessage(
      conversationID: conversationID,
      seq: 4,
      senderID: currentUserID,
      clientID: "sent"
    )
    await repository.enqueuePage(
      ChatMessagePage(messages: [message], otherLastRead: nil, hasMore: false)
    )
    let viewModel = makeConversation(repository: repository)
    await viewModel.load()
    let eventSource = TestStreamSource<RealtimeEvent>()
    let stateSource = TestStreamSource<RealtimeConnectionState>()
    viewModel.attachRealtime(events: eventSource.stream, state: stateSource.stream)

    eventSource.yield(
      .chatRead(conversationID: conversationID, userID: otherUserID, lastReadSeq: 4)
    )
    #expect(await chatEventually { viewModel.otherLastRead?.seq == 4 })
    eventSource.yield(
      .chatRead(conversationID: conversationID, userID: otherUserID, lastReadSeq: 3)
    )
    for _ in 0..<20 { await Task.yield() }
    #expect(viewModel.otherLastRead?.seq == 4)
  }

  @Test func deallocatedConversationReleasesItsRouterSubscriptions() async {
    let repository = TestChatRepository()
    let eventSource = TestStreamSource<RealtimeEvent>()
    let stateSource = TestStreamSource<RealtimeConnectionState>()
    let inbox = ChatInboxViewModel(repository: repository, currentUserID: currentUserID)
    inbox.attachRealtime(events: eventSource.stream, state: stateSource.stream)
    let inboxOnly = inbox.realtimeSubscriberCount

    var conversation: ConversationViewModel? = ConversationViewModel(
      conversationID: conversationID,
      currentUserID: currentUserID,
      repository: repository,
      sendCoordinator: ChatSendCoordinator(
        repository: repository,
        currentUserID: currentUserID
      ),
      inbox: inbox
    )
    #expect(conversation != nil)
    #expect((inbox.realtimeSubscriberCount ?? 0) > (inboxOnly ?? 0))

    conversation = nil
    #expect(await chatEventually { inbox.realtimeSubscriberCount == inboxOnly })
    inbox.clear()
  }
}

// Recovery must work without another push or a second visit to the tab.
extension ChatRealtimeTests {
  @Test func connectedConversationRecoversFailedHistoryWithoutAnotherEvent() async throws {
    let repository = TestChatRepository()
    let sleeper = ManualChatSleeper()
    let eventSource = TestStreamSource<RealtimeEvent>()
    let stateSource = TestStreamSource<RealtimeConnectionState>()
    let viewModel = makeConversation(repository: repository, sleeper: sleeper)
    viewModel.attachRealtime(events: eventSource.stream, state: stateSource.stream)
    stateSource.yield(.connected)
    try #require(await chatEventually { viewModel.isRealtimeConnected })
    await repository.enqueuePageFailure()
    await viewModel.load()
    let message = chatTestMessage(
      conversationID: conversationID, seq: 7, senderID: otherUserID, clientID: "history")
    await repository.enqueuePage(
      ChatMessagePage(messages: [message], otherLastRead: nil, hasMore: true))

    let polling = Task { await viewModel.pollUntilCancelled() }
    defer { polling.cancel() }
    try #require(await chatEventually { await sleeper.waiterCount() == 1 })
    await sleeper.resumeNext()
    #expect(await chatEventually { viewModel.messages == [message] && viewModel.error == nil })
    #expect(viewModel.hasMoreHistory)
    #expect(viewModel.didFinishInitialLoad)
    #expect(await repository.queries.map(\.mode) == [.latest, .latest])
    #expect(await sleeper.sleepCount == 1)
  }

  @Test func confirmedSendBeforeFirstSuccessfulFetchStillLoadsHistory() async throws {
    let repository = TestChatRepository()
    let viewModel = makeConversation(repository: repository)
    await repository.enqueuePageFailure()
    await viewModel.load()
    let older = chatTestMessage(
      conversationID: conversationID, seq: 6, senderID: otherUserID, clientID: "history")
    let sent = chatTestMessage(
      conversationID: conversationID, seq: 7, senderID: currentUserID, clientID: "sent")
    await repository.enqueueTextSend(.message(sent))
    viewModel.sendText("test")
    try #require(await chatEventually { viewModel.messages == [sent] })
    await repository.enqueuePage(
      ChatMessagePage(messages: [older, sent], otherLastRead: nil, hasMore: true))

    await viewModel.pollOnce()

    #expect(await repository.queries.map(\.mode) == [.latest, .latest])
    #expect(viewModel.messages == [older, sent])
    #expect(viewModel.hasMoreHistory)
  }

  @Test(arguments: [true, false])
  func missedMessageRecoversWithoutASecondPush(briefDisconnect: Bool) async throws {
    let repository = TestChatRepository()
    let sleeper = ManualChatSleeper()
    let eventSource = TestStreamSource<RealtimeEvent>()
    let stateSource = TestStreamSource<RealtimeConnectionState>()
    let viewModel = makeConversation(repository: repository, sleeper: sleeper)
    viewModel.attachRealtime(events: eventSource.stream, state: stateSource.stream)
    stateSource.yield(.connected)
    try #require(await chatEventually { viewModel.isRealtimeConnected })
    let first = chatTestMessage(
      conversationID: conversationID, seq: 1, senderID: otherUserID, clientID: "first")
    await repository.enqueuePage(
      ChatMessagePage(messages: [first], otherLastRead: nil, hasMore: false))
    await viewModel.load()
    let polling = Task { await viewModel.pollUntilCancelled() }
    defer { polling.cancel() }
    try #require(await chatEventually { viewModel.isPolling })

    if briefDisconnect {
      stateSource.yield(.disconnected)
    } else {
      await repository.enqueuePageFailure()
      eventSource.yield(.chatMessage(conversationID: conversationID, seq: 2, senderID: otherUserID))
    }
    try #require(await chatEventually { await sleeper.waiterCount() == 1 })
    #expect(viewModel.messages == [first])
    let missed = chatTestMessage(
      conversationID: conversationID, seq: 2, senderID: otherUserID, clientID: "missed")
    let sent = chatTestMessage(
      conversationID: conversationID, seq: 3, senderID: currentUserID, clientID: "mine")
    await repository.enqueueTextSend(.message(sent))
    viewModel.sendText("test")
    try #require(await chatEventually { viewModel.messages == [first, sent] })
    await repository.enqueuePage(
      ChatMessagePage(messages: [missed, sent], otherLastRead: nil, hasMore: false))
    if briefDisconnect {
      stateSource.yield(.connected)
    } else {
      await sleeper.resumeNext()
    }

    #expect(
      await chatEventually {
        viewModel.messages == [first, missed, sent] && viewModel.error == nil
      })
    let queries = await repository.queries.map(\.mode)
    #expect(
      queries
        == (briefDisconnect
          ? [.latest, .after(seq: 1)] : [.latest, .after(seq: 1), .after(seq: 1)]))
  }

  @Test(arguments: [true, false])
  func reconnectDuringEntryCatchesUpAfterSnapshot(loading: Bool) async throws {
    let repository = TestChatRepository()
    let sleeper = ManualChatSleeper()
    let events = TestStreamSource<RealtimeEvent>()
    let state = TestStreamSource<RealtimeConnectionState>()
    let viewModel = makeConversation(repository: repository, sleeper: sleeper)
    viewModel.attachRealtime(events: events.stream, state: state.stream)
    state.yield(.connected)
    try #require(await chatEventually { viewModel.isRealtimeConnected })
    await repository.suspendNextFetch()
    let load = Task { await viewModel.load() }
    try #require(await chatEventually { await repository.hasPendingFetch() })
    let first = chatTestMessage(
      conversationID: conversationID, seq: 1, senderID: otherUserID, clientID: "first")
    let missed = chatTestMessage(
      conversationID: conversationID, seq: 2, senderID: otherUserID, clientID: "missed")
    await repository.enqueuePage(
      ChatMessagePage(messages: [missed], otherLastRead: nil, hasMore: false))
    let snapshot = ChatMessagePage(messages: [first], otherLastRead: nil, hasMore: false)
    if !loading {
      await repository.resolvePendingFetch(with: snapshot)
      await load.value
    }
    state.yield(.disconnected)
    #expect(await chatEventually { !viewModel.isRealtimeConnected })
    state.yield(.connected)
    #expect(await chatEventually { viewModel.isRealtimeConnected })
    if loading {
      await repository.resolvePendingFetch(with: snapshot)
      await load.value
    }

    let polling = Task { await viewModel.pollUntilCancelled() }
    defer { polling.cancel() }
    #expect(await chatEventually { viewModel.messages == [first, missed] })
    #expect(await repository.queries.map(\.mode) == [.latest, .after(seq: 1)])
  }

  @Test func cancelledPollCannotClearANewerRetryOnReconnect() async throws {
    let repository = TestChatRepository()
    let sleeper = ManualChatSleeper()
    let events = TestStreamSource<RealtimeEvent>()
    let state = TestStreamSource<RealtimeConnectionState>()
    let viewModel = makeConversation(repository: repository, sleeper: sleeper)
    viewModel.attachRealtime(events: events.stream, state: state.stream)
    await viewModel.load()
    await repository.suspendNextFetch()
    let polling = Task { await viewModel.pollUntilCancelled() }
    defer { polling.cancel() }
    try #require(await chatEventually { await sleeper.waiterCount() == 1 })
    await sleeper.resumeNext()
    try #require(await chatEventually { await repository.hasPendingFetch() })

    // The old transport ignores cancellation and answers after the reconnect failed.
    await repository.enqueuePageFailure()
    state.yield(.connected)
    #expect(await chatEventually { viewModel.error != nil })
    await repository.resolvePendingFetch(
      with: ChatMessagePage(messages: [], otherLastRead: nil, hasMore: false))
    try #require(await chatEventually { await sleeper.waiterCount() == 1 })
    let missed = chatTestMessage(
      conversationID: conversationID, seq: 1, senderID: otherUserID, clientID: "missed")
    await repository.enqueuePage(
      ChatMessagePage(messages: [missed], otherLastRead: nil, hasMore: false))
    await sleeper.resumeNext()

    #expect(await chatEventually { viewModel.messages == [missed] })
  }

  private func makeConversation(
    repository: TestChatRepository, sleeper: ManualChatSleeper = ManualChatSleeper()
  ) -> ConversationViewModel {
    ConversationViewModel(
      conversationID: conversationID,
      currentUserID: currentUserID,
      repository: repository,
      sendCoordinator: ChatSendCoordinator(
        repository: repository,
        currentUserID: currentUserID
      ),
      sleep: { duration in try await sleeper.sleep(for: duration) }
    )
  }
}

private final class TestStreamSource<Element: Sendable>: @unchecked Sendable {
  let stream: AsyncStream<Element>
  private let continuation: AsyncStream<Element>.Continuation

  init() {
    var installedContinuation: AsyncStream<Element>.Continuation?
    stream = AsyncStream { installedContinuation = $0 }
    guard let installedContinuation else {
      preconditionFailure("Test stream continuation was not installed.")
    }
    continuation = installedContinuation
  }

  func yield(_ value: Element) {
    continuation.yield(value)
  }
}

private actor RealtimeEventRecorder {
  private(set) var events: [RealtimeEvent] = []

  init(stream: AsyncStream<RealtimeEvent>) {
    Task { [weak self] in
      for await event in stream {
        await self?.record(event)
      }
    }
  }

  private func record(_ event: RealtimeEvent) {
    events.append(event)
  }
}

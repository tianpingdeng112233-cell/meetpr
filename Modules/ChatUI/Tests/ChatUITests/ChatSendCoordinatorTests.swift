import CoreModels
import Foundation
import RepositoryContracts
import Testing

@testable import ChatUI

@Suite @MainActor struct ChatSendCoordinatorTests {
  private let currentUserID = chatTestUUID(1)
  private let conversationID = chatTestUUID(10)

  @Test func replayOfAcceptedWeekDateMessageDoesNotEnqueueAgain() async throws {
    let repository = TestChatRepository()
    let message = chatTestMessage(
      conversationID: conversationID, seq: 1, senderID: currentUserID, clientID: "move")
    await repository.enqueueTextSend(.message(message))
    let queue = ChatSendCoordinator(repository: repository, currentUserID: currentUserID)
    try await queue.sendTextOnce(in: conversationID, text: "W4", clientID: "move")
    queue.acknowledgeConfirmed(in: conversationID, clientID: "move")
    try await queue.sendTextOnce(in: conversationID, text: "W4", clientID: "move")
    #expect(await repository.textClientIDs == ["move"])
    #expect(queue.outbox(in: conversationID).isEmpty)
  }

  @Test func pollFirstReconcilesAndLatePostCannotReviveBubble() async {
    let repository = TestChatRepository()
    await repository.suspendTextSends()
    let confirmed = chatTestMessage(
      conversationID: conversationID,
      seq: 1,
      senderID: currentUserID,
      clientID: "same-client"
    )
    await repository.enqueuePage(
      ChatMessagePage(messages: [confirmed], otherLastRead: nil, hasMore: false)
    )
    let coordinator = ChatSendCoordinator(
      repository: repository,
      currentUserID: currentUserID
    )
    let viewModel = ConversationViewModel(
      conversationID: conversationID,
      currentUserID: currentUserID,
      repository: repository,
      sendCoordinator: coordinator
    )

    coordinator.sendText(
      in: conversationID,
      text: "消息",
      clientID: "same-client"
    )
    let sendStarted = await chatEventually {
      await repository.pendingTextClientIDs().contains("same-client")
    }
    #expect(sendStarted)

    await viewModel.pollOnce()
    #expect(viewModel.messages.map(\.id) == [confirmed.id])
    #expect(coordinator.outbox(in: conversationID).isEmpty)

    await repository.resolveText(clientID: "same-client", with: .success(confirmed))
    let stayedSettled = await chatEventually {
      await MainActor.run { coordinator.outbox(in: self.conversationID).isEmpty }
    }
    #expect(stayedSettled)
  }

  @Test func postFirstIsConfirmedUntilViewModelAcknowledgesIt() async {
    let repository = TestChatRepository()
    let confirmed = chatTestMessage(
      conversationID: conversationID,
      seq: 2,
      senderID: currentUserID,
      clientID: "post-first"
    )
    await repository.enqueueTextSend(.message(confirmed))
    let coordinator = ChatSendCoordinator(
      repository: repository,
      currentUserID: currentUserID
    )

    coordinator.sendText(
      in: conversationID,
      text: "消息",
      clientID: "post-first"
    )
    let didConfirm = await chatEventually {
      await MainActor.run {
        guard let item = coordinator.outbox(in: self.conversationID).first else {
          return false
        }
        if case .confirmed = item.state {
          return true
        }
        return false
      }
    }
    #expect(didConfirm)

    let viewModel = ConversationViewModel(
      conversationID: conversationID,
      currentUserID: currentUserID,
      repository: repository,
      sendCoordinator: coordinator
    )

    #expect(viewModel.messages.map(\.id) == [confirmed.id])
    #expect(coordinator.outbox(in: conversationID).isEmpty)
  }

  @Test func concurrentSendsAreKeptAsIndependentOutboxItems() async {
    let repository = TestChatRepository()
    let first = chatTestMessage(
      conversationID: conversationID,
      seq: 1,
      senderID: currentUserID,
      clientID: "first"
    )
    let second = chatTestMessage(
      conversationID: conversationID,
      seq: 2,
      senderID: currentUserID,
      clientID: "second"
    )
    await repository.enqueueTextSend(.message(first))
    await repository.enqueueTextSend(.message(second))
    let coordinator = ChatSendCoordinator(
      repository: repository,
      currentUserID: currentUserID
    )

    coordinator.sendText(in: conversationID, text: "一", clientID: "first")
    coordinator.sendText(in: conversationID, text: "二", clientID: "second")
    let bothConfirmed = await chatEventually {
      await MainActor.run {
        coordinator.outbox(in: self.conversationID).count == 2
          && coordinator.outbox(in: self.conversationID).allSatisfy {
            if case .confirmed = $0.state { return true }
            return false
          }
      }
    }
    #expect(bothConfirmed)

    let viewModel = ConversationViewModel(
      conversationID: conversationID,
      currentUserID: currentUserID,
      repository: repository,
      sendCoordinator: coordinator
    )
    #expect(viewModel.messages.map(\.seq) == [1, 2])
    #expect(coordinator.outbox(in: conversationID).isEmpty)
  }

  @Test func failedSendSurvivesReentryAndRetryReusesClientID() async {
    let repository = TestChatRepository()
    let confirmed = chatTestMessage(
      conversationID: conversationID,
      seq: 1,
      senderID: currentUserID,
      clientID: "retry-client"
    )
    await repository.enqueueTextSend(.failure)
    await repository.enqueueTextSend(.message(confirmed))
    let coordinator = ChatSendCoordinator(
      repository: repository,
      currentUserID: currentUserID
    )

    coordinator.sendText(
      in: conversationID,
      text: "离页后失败",
      clientID: "retry-client"
    )
    let didFail = await chatEventually {
      await MainActor.run {
        guard let item = coordinator.outbox(in: self.conversationID).first else {
          return false
        }
        if case .failed = item.state { return true }
        return false
      }
    }
    #expect(didFail)

    let reenteredViewModel = ConversationViewModel(
      conversationID: conversationID,
      currentUserID: currentUserID,
      repository: repository,
      sendCoordinator: coordinator
    )
    #expect(reenteredViewModel.pending.map(\.clientID) == ["retry-client"])

    reenteredViewModel.retry(clientID: "retry-client")
    let didRetry = await chatEventually {
      await MainActor.run { reenteredViewModel.messages.map(\.id) == [confirmed.id] }
    }
    #expect(didRetry)
    #expect(await repository.textClientIDs == ["retry-client", "retry-client"])
  }

  @Test func successfulSendWhilePoppedIsTransferredOnReentry() async {
    let repository = TestChatRepository()
    await repository.suspendTextSends()
    let confirmed = chatTestMessage(
      conversationID: conversationID,
      seq: 1,
      senderID: currentUserID,
      clientID: "popped-success"
    )
    let coordinator = ChatSendCoordinator(
      repository: repository,
      currentUserID: currentUserID
    )
    coordinator.sendText(
      in: conversationID,
      text: "离页后成功",
      clientID: "popped-success"
    )
    _ = await chatEventually {
      await repository.pendingTextClientIDs().contains("popped-success")
    }

    await repository.resolveText(clientID: "popped-success", with: .success(confirmed))
    let confirmedWithoutView = await chatEventually {
      await MainActor.run {
        guard let item = coordinator.outbox(in: self.conversationID).first else {
          return false
        }
        if case .confirmed = item.state { return true }
        return false
      }
    }
    #expect(confirmedWithoutView)

    let reenteredViewModel = ConversationViewModel(
      conversationID: conversationID,
      currentUserID: currentUserID,
      repository: repository,
      sendCoordinator: coordinator
    )
    #expect(reenteredViewModel.messages.map(\.id) == [confirmed.id])
    #expect(coordinator.outbox(in: conversationID).isEmpty)
  }

}

extension ChatSendCoordinatorTests {
  @Test func editingBlockedNotePreservesTheUploadedVideo() async throws {
    let repository = TestChatRepository()
    await repository.enqueueSetRefSend(.blocked)
    let sender = ChatSendCoordinator(repository: repository, currentUserID: currentUserID)
    let localID = UUID()
    let videoID = UUID()
    let events = AsyncStream.makeStream(of: SetRefVideoUploadEvent.self)
    let source = SetRefSourceSnapshot(
      source: .logged, exerciseName: "Bench", setNumber: 1, setTotal: 3, weightKg: "60",
      reps: 5, repsMax: nil, rpe: nil, dayDate: "2026-11-30", setLogId: UUID(), planSetId: nil)
    let intent = try sender.makeSetRefIntent(
      in: conversationID, source: source, note: "original",
      video: .uploading(localAttachmentID: localID, events: events.stream))
    sender.sendSetRef(intent)
    events.continuation.yield(.ready(localAttachmentID: localID, videoID: videoID))
    events.continuation.finish()
    let blocked = try #require(
      await sender.takeBlockedDraft(in: conversationID, clientID: intent.clientID))
    #expect(sender.outbox(in: conversationID).isEmpty)
    let edited = try sender.sendEdited(blocked, text: "edited")
    #expect(await sender.contentWasBlocked(in: conversationID, clientID: edited) == false)
    #expect(await repository.setRefVideoIDs == [videoID, videoID])
    #expect(await repository.setRefBodies.last?.hasSuffix("edited") == true)
  }

  @Test func blockedTextReturnsToComposerWithoutRetry() async {
    let repository = TestChatRepository()
    await repository.enqueueTextSend(.blocked)
    let coordinator = ChatSendCoordinator(repository: repository, currentUserID: currentUserID)
    let clientID = coordinator.sendText(in: conversationID, text: "rejected text")
    let blocked = await coordinator.contentWasBlocked(in: conversationID, clientID: clientID)
    #expect(blocked)
    #expect(coordinator.outbox(in: conversationID).isEmpty)
    coordinator.retry(in: conversationID, clientID: clientID)
    #expect(coordinator.outbox(in: conversationID).isEmpty)
  }
}

extension ChatSendCoordinatorTests {
  @Test func phoneAndLinkInNormalTextReachTheRepository() async {
    let repository = TestChatRepository()
    let text = "13800000001 https://example.com/training"
    let sent = chatTestMessage(
      conversationID: conversationID, seq: 1, senderID: currentUserID, clientID: "contact",
      text: text)
    await repository.enqueueTextSend(.message(sent))
    let coordinator = ChatSendCoordinator(repository: repository, currentUserID: currentUserID)
    let clientID = coordinator.sendText(in: conversationID, text: text, clientID: "contact")
    #expect(await coordinator.contentWasBlocked(in: conversationID, clientID: clientID) == false)
    guard case .confirmed(let message) = coordinator.outbox(in: conversationID).first?.state else {
      Issue.record("Expected the message to be delivered")
      return
    }
    #expect(message.text == text)
  }
}

extension ChatSendCoordinatorTests {
  @Test func retryRejectedAfterNetworkFailureRestoresDraft() async throws {
    let repository = TestChatRepository()
    await repository.enqueueTextSend(.failure)
    await repository.enqueueTextSend(.blocked)
    let coordinator = ChatSendCoordinator(repository: repository, currentUserID: currentUserID)
    let clientID = coordinator.sendText(in: conversationID, text: "editable draft")
    #expect(await coordinator.contentWasBlocked(in: conversationID, clientID: clientID) == false)
    let failed = try #require(coordinator.outbox(in: conversationID).first)
    coordinator.retry(in: conversationID, clientID: failed.clientID)
    #expect(
      await coordinator.takeBlockedDraft(in: conversationID, clientID: failed.clientID)?.text
        == "editable draft")
    #expect(coordinator.outbox(in: conversationID).isEmpty)
  }
}

extension ChatSendCoordinatorTests {
  @Test func rejectedSharesKeepEachQuestionAndVideoBySendID() async throws {
    let repository = TestChatRepository()
    let sender = ChatSendCoordinator(repository: repository, currentUserID: currentUserID)
    var intents: [(SetRefSendIntent, UUID)] = []
    for index in 1...2 {
      let video = UUID()
      let question = "question \(index)"
      let source = SetRefSourceSnapshot(
        source: .logged, exerciseName: "Bench", setNumber: index, setTotal: 3, weightKg: "60",
        reps: 5, repsMax: nil, rpe: nil, dayDate: "2026-11-30", setLogId: UUID(), planSetId: nil)
      let intent = try sender.makeSetRefIntent(
        in: conversationID, source: source, note: question, video: .ready(videoID: video))
      await repository.enqueueSetRefSend(.blocked)
      sender.sendSetRef(intent)
      intents.append((intent, video))
    }
    for (intent, video) in intents.reversed() {
      let question = "question \(intent.setRef.setNumber)"
      let draft = try #require(
        await sender.takeBlockedDraft(in: conversationID, clientID: intent.clientID))
      #expect(draft.text == question)
      let edited = try sender.sendEdited(draft, text: question + " edited")
      #expect(await sender.contentWasBlocked(in: conversationID, clientID: edited) == false)
      #expect(await repository.setRefVideoIDs.last == video)
      #expect(await repository.sentSetRefs.last == intent.setRef)
    }
  }

  @Test func blockedExerciseRetryKeepsReferenceWhenEdited() async throws {
    let repository = TestChatRepository()
    let sender = ChatSendCoordinator(repository: repository, currentUserID: currentUserID)
    let reference = ExerciseRefV1(
      exerciseName: "Bench", dayDate: "2026-11-30", planDayID: nil,
      planExerciseID: nil, exerciseID: UUID())
    await repository.enqueueTextSend(.failure)
    let id = sender.sendExerciseNote(
      in: conversationID, reference: reference, note: "note", english: false)
    #expect(await sender.contentWasBlocked(in: conversationID, clientID: id) == false)
    await repository.enqueueTextSend(.blocked)
    sender.retry(in: conversationID, clientID: id)
    let draft = try #require(await sender.takeBlockedDraft(in: conversationID, clientID: id))
    #expect(draft.text == "note")
    let edited = try sender.sendEdited(draft, text: "updated")
    let item = try #require(sender.outbox(in: conversationID).first { $0.clientID == edited })
    #expect(
      item.draft
        == .exerciseNote(
          body: reference.body(note: "updated", english: false), reference: reference))
  }
}

extension ChatSendCoordinatorTests {
  @Test func lateRejectionPreservesBothFullLengthInputs() async throws {
    let repository = TestChatRepository()
    let sender = ChatSendCoordinator(repository: repository, currentUserID: currentUserID)
    await repository.enqueueTextSend(.blocked)
    let original = String(repeating: "旧", count: ConversationViewModel.maximumTextLength)
    let id = sender.sendText(in: conversationID, text: original)
    var composer = ChatComposerDrafts()
    let newText = String(repeating: "新", count: ConversationViewModel.maximumTextLength)
    composer.text = newText
    let blocked = try #require(await sender.takeBlockedDraft(in: conversationID, clientID: id))
    let exceedsLimit = composer.restore(blocked)
    #expect(exceedsLimit)
    #expect(composer.text == original)
    composer.finishEditing()
    #expect(composer.text == newText)
  }
}

import CoreModels
import Foundation
import RepositoryContracts
import Testing

@testable import ChatUI

@MainActor
@Test func reportSelectionPersistsOnBackAndClearsOnCancel() async throws {
  let repository = TestChatRepository()
  let conversation = UUID()
  let student = UUID()
  let coach = UUID()
  let model = ConversationViewModel(
    conversationID: conversation, currentUserID: student, repository: repository,
    sendCoordinator: ChatSendCoordinator(repository: repository, currentUserID: student))
  model.beginReport()
  for seq in 1...51 {
    let message = chatTestMessage(
      conversationID: conversation, seq: seq, senderID: coach, clientID: String(seq))
    if let item = model.reportItem(for: message) { model.toggleReportItem(item) }
  }
  let own = chatTestMessage(
    conversationID: conversation, seq: 52, senderID: student, clientID: "own")
  #expect(model.reportItem(for: own) == nil)
  #expect(model.selectedReportItems.count == 50)
  let selection = model.selectedReportItems
  model.showReportReasons()
  #expect(model.reportReason == nil)
  model.backToReportSelection()
  #expect(model.selectedReportItems == selection)
  model.cancelReport()
  #expect(model.selectedReportItems.isEmpty)
  model.beginReport()
  model.showReportReasons()
  model.reportReason = .other
  model.reportExplanation = "detail"
  await model.submitReport()
  #expect(model.reportStep == .reason)
  #expect(model.reportReason == .other)
  #expect(model.reportExplanation == "detail")
  #expect(model.reportFailed)
}

@MainActor
@Test func zeroItemReportWaitsForReasonAndSubmitsOnlyOnce() async {
  let repository = TestChatRepository()
  let student = UUID()
  let conversation = UUID()
  let model = ConversationViewModel(
    conversationID: conversation, currentUserID: student, repository: repository,
    sendCoordinator: ChatSendCoordinator(repository: repository, currentUserID: student))
  model.beginReport()
  model.showReportReasons()
  #expect(await model.submitReport() == false)
  model.reportReason = .harassment
  model.reportExplanation = " Optional note "
  await repository.holdReport()
  let submission = Task { await model.submitReport() }
  let pending = await chatEventually { await repository.reportCount == 1 }
  #expect(pending)
  #expect(await model.submitReport() == false)
  await repository.acceptReport()
  #expect(await submission.value)
  #expect(model.reportStep == nil)
  #expect(model.reportReason == nil)
  #expect(model.reportExplanation.isEmpty)
  #expect(await repository.reportCount == 1)
  #expect(await repository.submittedExplanation == "Optional note")
}

@MainActor
@Test func reportKeepsCoachSelectionWhenEarlierMessagesLoad() async throws {
  let repository = TestChatRepository()
  let conversation = UUID()
  let coach = UUID()
  let student = UUID()
  let current = chatTestMessage(
    conversationID: conversation, seq: 2, senderID: coach, clientID: "2")
  let earlier = chatTestMessage(
    conversationID: conversation, seq: 1, senderID: coach, clientID: "1")
  let model = ConversationViewModel(
    conversationID: conversation, currentUserID: student, repository: repository,
    sendCoordinator: ChatSendCoordinator(repository: repository, currentUserID: student))
  await repository.enqueuePage(.init(messages: [current], otherLastRead: nil, hasMore: true))
  await model.load()
  model.beginReport()
  await model.refreshLoadedReportMessages()
  let item = try #require(model.reportItem(for: current))
  model.toggleReportItem(item)
  await repository.enqueuePage(.init(messages: [earlier], otherLastRead: nil, hasMore: false))
  await model.loadOlder()
  #expect(model.messages.map(\.seq) == [1, 2])
  #expect(model.selectedReportItems == [item])
}

@MainActor
@Test(arguments: ["timeline", "image", "video", "report-entry"])
func reloadedRemovedMessageDropsOutOfReport(route: String) async throws {
  let repository = TestChatRepository()
  let student = UUID()
  let conversation = UUID()
  let url = URL(string: "https://example.com/media")
  let original = ChatMessage(
    id: UUID(), conversationID: conversation, seq: 1, senderID: UUID(),
    kind: route == "image" ? .image : .text, text: nil, attachmentID: nil,
    imageURL: route == "image" ? url : nil, imageExpiresIn: nil,
    videoID: route == "video" ? UUID() : nil, videoURL: route == "video" ? url : nil,
    clientID: "1", createdAt: Date())
  let removed = ChatMessage(
    id: original.id, conversationID: conversation, seq: 1, senderID: original.senderID,
    kind: .text, removed: true, text: "该内容已被移除", attachmentID: nil, imageURL: nil,
    imageExpiresIn: nil, clientID: "1", createdAt: original.createdAt)
  let model = ConversationViewModel(
    conversationID: conversation, currentUserID: student, repository: repository,
    sendCoordinator: ChatSendCoordinator(repository: repository, currentUserID: student))
  await repository.enqueuePage(.init(messages: [original], otherLastRead: nil, hasMore: false))
  await model.load()
  if route == "report-entry" {
    await repository.enqueuePage(.init(messages: [removed], otherLastRead: nil, hasMore: false))
  }
  model.beginReport()
  let previouslySelectable = try #require(model.reportItem(for: original))
  model.toggleReportItem(previouslySelectable)
  if route != "report-entry" {
    await model.refreshLoadedReportMessages()
    await repository.enqueuePage(.init(messages: [removed], otherLastRead: nil, hasMore: false))
  }
  switch route {
  case "report-entry": await model.refreshLoadedReportMessages()
  case "image": await model.imageLoadingFailed(messageID: original.id)
  case "video": _ = try? await model.videoPlaybackURL(messageID: original.id, forceRenewal: true)
  default: await model.load()
  }
  #expect(model.messages.first?.isRemoved == true)
  #expect(model.reportItem(for: removed) == nil)
  model.toggleReportItem(previouslySelectable)
  #expect(model.selectedReportItems.isEmpty)
}

@MainActor
@Test func reportRefreshLeavesEarlierHistoryForNormalPagination() async throws {
  let repository = TestChatRepository()
  let conversation = UUID()
  let coach = UUID()
  let student = UUID()
  let current = chatTestMessage(
    conversationID: conversation, seq: 3, senderID: coach, clientID: "3")
  let earlier = chatTestMessage(
    conversationID: conversation, seq: 2, senderID: coach, clientID: "2")
  let removed = ChatMessage(
    id: UUID(), conversationID: conversation, seq: 1, senderID: coach, kind: .text,
    removed: true, text: nil, attachmentID: nil, imageURL: nil, imageExpiresIn: nil,
    clientID: "1", createdAt: Date())
  let model = ConversationViewModel(
    conversationID: conversation, currentUserID: student, repository: repository,
    sendCoordinator: ChatSendCoordinator(repository: repository, currentUserID: student))
  await repository.enqueuePage(.init(messages: [current], otherLastRead: nil, hasMore: true))
  await model.load()
  await repository.enqueuePage(
    .init(messages: [removed, earlier, current], otherLastRead: nil, hasMore: false))
  model.beginReport()
  await model.refreshLoadedReportMessages()
  #expect(model.messages.map(\.id) == [current.id])
  #expect(model.hasMoreHistory)
  await repository.enqueuePage(
    .init(messages: [removed, earlier], otherLastRead: nil, hasMore: false))
  await model.loadOlder()
  #expect(await repository.queries.last == (try .before(seq: 3, limit: 50)))
  #expect(model.messages.map(\.seq) == [1, 2, 3])
}

@MainActor
@Test func reportSubmissionWaitsForTheRemovalReview() async throws {
  let repository = TestChatRepository()
  let student = UUID()
  let conversation = UUID()
  let original = chatTestMessage(
    conversationID: conversation, seq: 1, senderID: UUID(), clientID: "1")
  let removed = ChatMessage(
    id: original.id, conversationID: conversation, seq: 1, senderID: original.senderID,
    kind: .text, removed: true, text: nil, attachmentID: nil, imageURL: nil,
    imageExpiresIn: nil, clientID: "1", createdAt: original.createdAt)
  let model = ConversationViewModel(
    conversationID: conversation, currentUserID: student, repository: repository,
    sendCoordinator: ChatSendCoordinator(repository: repository, currentUserID: student))
  await repository.enqueuePage(.init(messages: [original], otherLastRead: nil, hasMore: false))
  await model.load()
  await repository.suspendNextFetch()
  model.beginReport()
  let review = Task { await model.refreshLoadedReportMessages() }
  #expect(!model.isWaitingForReportReview)
  try #require(await chatEventually { await repository.hasPendingFetch() })
  model.toggleReportItem(try #require(model.reportItem(for: original)))
  model.showReportReasons()
  #expect(model.isWaitingForReportReview)
  model.reportReason = .other
  await repository.holdReport()
  let submission = Task { await model.submitReport() }
  try #require(await chatEventually { model.isSubmittingReport })
  #expect(await repository.reportCount == 0)
  await repository.resolvePendingFetch(
    with: .init(messages: [removed], otherLastRead: nil, hasMore: false))
  #expect(await review.value)
  #expect(!model.isWaitingForReportReview)
  try #require(await chatEventually { await repository.reportCount == 1 })
  #expect(await repository.submittedItems == [])
  await repository.acceptReport()
  #expect(await submission.value)
}

@MainActor
@Test func reportValidatesExplanationInUTF16Units() async {
  let repository = TestChatRepository()
  let student = UUID()
  let model = ConversationViewModel(
    conversationID: UUID(), currentUserID: student, repository: repository,
    sendCoordinator: ChatSendCoordinator(repository: repository, currentUserID: student))
  model.beginReport()
  model.showReportReasons()
  model.reportReason = .other
  model.reportExplanation = String(repeating: "🙂", count: 251)
  #expect(await model.submitReport() == false)
  #expect(!model.reportFailed)
  model.updateReportExplanation(String(repeating: "🙂", count: 251))
  #expect(model.reportExplanation == String(repeating: "🙂", count: 250))
  let almostFull = String(repeating: "a", count: 499)
  model.updateReportExplanation(almostFull + "🙂")
  #expect(model.reportExplanation == almostFull)
  model.updateReportExplanation(almostFull + "字")
  await repository.holdReport()
  let submission = Task { await model.submitReport() }
  #expect(await chatEventually { await repository.reportCount == 1 })
  await repository.acceptReport()
  #expect(await submission.value)
  #expect(await repository.submittedExplanation == almostFull + "字")
}

@MainActor
@Test func reportRetriesFailedFeedbackReviewBeforeSending() async throws {
  let repository = TestChatRepository()
  let student = UUID()
  let coach = UUID()
  let item = CoachFeedback(
    id: UUID(), coachID: coach, studentID: student, text: "Original", postedAt: Date())
  let removed = CoachFeedback(
    id: item.id, coachID: coach, studentID: student, removed: true, text: "",
    postedAt: item.postedAt)
  let model = ConversationViewModel(
    conversationID: UUID(), currentUserID: student, repository: repository,
    sendCoordinator: ChatSendCoordinator(repository: repository, currentUserID: student))
  let (responses, continuation) = AsyncStream<[CoachFeedback]>.makeStream()
  var attempts = 0
  model.beginReport {
    attempts += 1
    if attempts == 1 { return nil }
    var replies = responses.makeAsyncIterator()
    return await replies.next()
  }
  model.toggleReportItem(try #require(model.reportItem(for: item, coachID: coach)))
  model.showReportReasons()
  model.reportReason = .other
  await repository.holdReport()
  #expect(await model.submitReport() == false)
  #expect(model.reportFailed)
  #expect(model.selectedReportItems.count == 1)
  let retry = Task { await model.submitReport() }
  try #require(await chatEventually { attempts == 2 && model.isSubmittingReport })
  #expect(await repository.reportCount == 0)
  continuation.yield([removed])
  continuation.finish()
  try #require(await chatEventually { await repository.reportCount == 1 })
  #expect(await repository.submittedItems == [])
  await repository.acceptReport()
  #expect(await retry.value)
}

@MainActor
@Test func rejectedReportRechecksSelectionBeforeRetry() async throws {
  let repository = TestChatRepository()
  let student = UUID()
  let conversation = UUID()
  let original = chatTestMessage(
    conversationID: conversation, seq: 1, senderID: UUID(), clientID: "1")
  let removed = ChatMessage(
    id: original.id, conversationID: conversation, seq: 1, senderID: original.senderID,
    kind: .text, removed: true, text: nil, attachmentID: nil, imageURL: nil,
    imageExpiresIn: nil, clientID: "1", createdAt: original.createdAt)
  let model = ConversationViewModel(
    conversationID: conversation, currentUserID: student, repository: repository,
    sendCoordinator: ChatSendCoordinator(repository: repository, currentUserID: student))
  await repository.enqueuePage(.init(messages: [original], otherLastRead: nil, hasMore: false))
  await model.load()
  await repository.enqueuePage(.init(messages: [original], otherLastRead: nil, hasMore: false))
  model.beginReport()
  #expect(await model.refreshLoadedReportMessages())
  model.toggleReportItem(try #require(model.reportItem(for: original)))
  model.showReportReasons()
  model.reportReason = .other
  model.reportExplanation = "detail"
  // The platform removes the message while the student is on the reason page, so the
  // first submission is refused (an unheld test report throws like a 422).
  #expect(await model.submitReport() == false)
  #expect(model.reportFailed)
  #expect(model.reportReason == .other)
  #expect(model.reportExplanation == "detail")
  await repository.enqueuePage(.init(messages: [removed], otherLastRead: nil, hasMore: false))
  await repository.holdReport()
  let retry = Task { await model.submitReport() }
  try #require(await chatEventually { await repository.reportCount == 1 })
  #expect(await repository.submittedItems == [])
  await repository.acceptReport()
  #expect(await retry.value)
}

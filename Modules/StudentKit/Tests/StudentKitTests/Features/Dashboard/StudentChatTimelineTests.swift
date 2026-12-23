import ChatUI
import CoreModels
import Foundation
import Testing

@testable import StudentKit

@Test func studentChatTimelineMergesAllFourPresentationKindsByTimestamp() throws {
  let conversationID = UUID()
  let studentID = UUID()
  let coachID = UUID()
  let base = Date(timeIntervalSince1970: 1_800_000_000)
  let coachMessage = message(
    conversationID: conversationID,
    senderID: coachID,
    sequence: 1,
    text: "教练消息",
    at: base.addingTimeInterval(20)
  )
  let studentMessage = message(
    conversationID: conversationID,
    senderID: studentID,
    sequence: 2,
    text: "我的消息",
    at: base.addingTimeInterval(40)
  )
  let plan = DashboardPlanNotice(
    signature: DashboardPlanSignature(plan: StudentDemoSeed.makePlanView()),
    weekIndex: 1,
    occurredAt: base
  )
  let feedback = CoachFeedback(
    id: UUID(),
    coachID: coachID,
    studentID: studentID,
    text: "教练反馈",
    postedAt: base.addingTimeInterval(60)
  )

  let merged = StudentChatTimeline.merged(
    messages: [studentMessage, coachMessage],
    plan: plan,
    feedback: [feedback]
  )

  #expect(merged.count == 4)
  #expect(merged.map(\.occurredAt) == merged.map(\.occurredAt).sorted())
  #expect(itemKind(merged[0]) == .plan)
  #expect(itemKind(merged[1]) == .coachMessage)
  #expect(itemKind(merged[2]) == .studentMessage)
  #expect(itemKind(merged[3]) == .feedback)
}

@Test func coachTabEntryWaitsForBothSourcesBeforeChoosingFirstUnreadOrLatest() {
  let unread = CoachFeedback(
    id: UUID(), coachID: UUID(), studentID: UUID(), text: "未读", postedAt: .distantPast)
  let latest = message(
    conversationID: UUID(), senderID: UUID(), sequence: 1, text: "最新", at: .now)
  let feedbackOnly = StudentChatTimeline.merged(messages: [], plan: nil, feedback: [unread])
  let chatOnly = StudentChatTimeline.merged(messages: [latest], plan: nil, feedback: [])
  let merged = StudentChatTimeline.merged(messages: [latest], plan: nil, feedback: [unread])

  let entry = StudentChatTimeline.entry(items:chatSettled:noticesSettled:)
  #expect(entry(feedbackOnly, false, true) == .waiting)
  #expect(entry(chatOnly, true, false) == .waiting)
  #expect(entry(merged, true, true) == .position(feedbackOnly[0].id))
  #expect(entry(chatOnly, true, true) == .position(chatOnly[0].id))
  #expect(entry([], true, true) == .position(nil))
}

@Test func coachTabShowsRetryWhenRefreshingAnEmptyConversationFails() {
  let presentation = StudentChatTimeline.presentation(entryReady:hasItems:hasLoadError:)
  #expect(presentation(false, false, false) == .loading)
  #expect(presentation(true, false, false) == .empty)
  #expect(presentation(true, false, true) == .failed)
  #expect(presentation(true, true, true) == .content)
  #expect(presentation(true, true, false) == .content)
}

@Test func entryAnchorCompensatesForPosterResizeAndReleasesForNativeScrolling() {
  func sample(y: CGFloat, contentBottom: CGFloat) -> StudentChatTimeline.EntryGeometry {
    .init(
      row: CGRect(x: 0, y: y, width: 300, height: 200),
      viewportHeight: 500, bottomInContent: contentBottom)
  }
  let aligned = sample(y: 300, contentBottom: 1_000)
  let resized = sample(y: 390, contentBottom: 1_090)
  let scrolled = sample(y: 390, contentBottom: 1_000)
  #expect(aligned.action(after: aligned, presented: false) == .reveal)
  #expect(resized.action(after: aligned, presented: false) == .align)
  #expect(resized.action(after: aligned, presented: true) == .align)
  #expect(scrolled.action(after: aligned, presented: true) == .release)
  #expect(aligned.action(after: aligned, presented: true) == .none)
}

private enum TimelineItemKind: Equatable {
  case plan
  case coachMessage
  case studentMessage
  case feedback
}

private func itemKind(_ item: StudentChatTimelineItem) -> TimelineItemKind {
  switch item {
  case .plan:
    .plan
  case .chat(.pending):
    .studentMessage
  case .chat(.message(let message, _)):
    message.text == "教练消息" ? .coachMessage : .studentMessage
  case .feedback:
    .feedback
  }
}

@Test func feedbackReadVisibilityMatchesMockupFiftyFivePercentBoundary() {
  let viewport = CGRect(x: 0, y: 0, width: 300, height: 200)
  let exactlyFiftyFivePercent = CGRect(x: 0, y: 145, width: 300, height: 100)
  let belowFiftyFivePercent = CGRect(x: 0, y: 146, width: 300, height: 100)

  #expect(
    StudentChatTimeline.visibleFraction(
      card: exactlyFiftyFivePercent,
      viewport: viewport
    ) == 0.55
  )
  #expect(
    StudentChatTimeline.visibleFraction(
      card: belowFiftyFivePercent,
      viewport: viewport
    ) == 0.54
  )
  #expect(
    StudentChatTimeline.visibleFraction(card: .zero, viewport: viewport) == 0
  )
}

@Test func chatVideoLabelUsesSameOneBasedSetNumberAsFeedbackArchive() {
  let video = CoachFeedbackVideo(
    id: UUID(),
    exerciseName: "暂停深蹲",
    setIndex: 0
  )

  #expect(
    FeedbackVideoPresentation.summary(video).contains(
      studentCopy("第1组", traditional: "第1組", english: "Set 1")))
  #expect(
    StudentChatTimeline.videoLabel(for: video)
      == studentCopy("我的暂停深蹲 · 第 1 组", traditional: "我的暂停深蹲 · 第 1 組", english: "My 暂停深蹲 · Set 1"))
}

@Test func chatVideoLabelUsesTheLocalizedExerciseNameAndSetNumber() {
  let video = CoachFeedbackVideo(
    id: UUID(),
    exerciseName: "暂停深蹲",
    exerciseNameEn: "Pause Squat",
    setIndex: 0
  )

  #expect(
    StudentChatTimeline.videoLabel(for: video, locale: studentTestLocale)
      == studentCopy(
        "我的暂停深蹲 · 第 1 组", traditional: "我的暂停深蹲 · 第 1 組", english: "My Pause Squat · Set 1")
  )
}

@MainActor
// swiftlint:disable:next function_body_length
@Test func studentChatHistoryPagingPrependsOlderMessagesAndReturnsStableAnchor() async {
  let conversationID = UUID()
  let studentID = UUID()
  let coachID = UUID()
  let base = Date(timeIntervalSince1970: 1_800_000_000)
  let messages = (1...3).map { sequence in
    message(
      conversationID: conversationID,
      senderID: studentID,
      sequence: sequence,
      text: "消息 \(sequence)",
      at: base.addingTimeInterval(Double(sequence))
    )
  }
  let repository = InMemoryChatRepository(
    currentUserID: studentID,
    seed: ChatDemoSeed(
      conversations: [
        ChatConversation(
          id: conversationID,
          otherPartyID: coachID,
          otherPartyName: "周教练",
          lastMessagePreview: "消息 3",
          lastMessageAt: messages.last?.createdAt,
          unreadCount: 0,
          myLastRead: nil,
          otherLastRead: nil
        )
      ],
      messagesByConversationID: [conversationID: messages],
      otherPartyNames: [coachID: "周教练"]
    )
  )
  let viewModel = ConversationViewModel(
    conversationID: conversationID,
    currentUserID: studentID,
    repository: repository,
    sendCoordinator: ChatSendCoordinator(
      repository: repository,
      currentUserID: studentID
    ),
    pageLimit: 2
  )

  await viewModel.load()
  #expect(viewModel.messages.map(\.seq) == [2, 3])
  #expect(viewModel.hasMoreHistory)

  let anchor = await StudentChatTimeline.loadOlderPreservingPosition(
    in: viewModel,
    plan: nil,
    feedback: []
  )

  #expect(viewModel.messages.map(\.seq) == [1, 2, 3])
  #expect(anchor == "message-\(messages[1].id.uuidString)")
  #expect(!viewModel.hasMoreHistory)
}

private func message(
  conversationID: UUID,
  senderID: UUID,
  sequence: Int,
  text: String,
  at date: Date
) -> ChatMessage {
  ChatMessage(
    id: UUID(),
    conversationID: conversationID,
    seq: sequence,
    senderID: senderID,
    kind: .text,
    text: text,
    attachmentID: nil,
    imageURL: nil,
    imageExpiresIn: nil,
    clientID: "message-\(sequence)",
    createdAt: date
  )
}

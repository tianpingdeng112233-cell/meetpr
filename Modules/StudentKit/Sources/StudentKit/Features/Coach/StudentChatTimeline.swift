import ChatUI
import CoreModels
import DesignSystem
import Foundation

enum StudentChatTimelineItem: Identifiable, Sendable {
  case chat(ChatTimelineItem)
  case plan(DashboardPlanNotice)
  case feedback(CoachFeedback)

  var id: String {
    switch self {
    case .chat(let item):
      item.id
    case .plan(let notice):
      "plan-\(notice.signature.rawValue)"
    case .feedback(let feedback):
      "feedback-\(feedback.id.uuidString)"
    }
  }

  var occurredAt: Date {
    switch self {
    case .chat(let item):
      item.groupingDate
    case .plan(let notice):
      notice.occurredAt
    case .feedback(let feedback):
      feedback.postedAt
    }
  }
  var timestamp: Date {
    if case .chat(let item) = self { return item.timestamp }
    return occurredAt
  }

}

enum StudentChatTimeline {
  static let feedbackReadVisibilityThreshold = 0.55

  enum Entry: Equatable {
    case waiting
    case position(String?)
  }

  static func entry(
    items: [StudentChatTimelineItem], chatSettled: Bool, noticesSettled: Bool
  ) -> Entry {
    guard chatSettled && noticesSettled else { return .waiting }
    let unread = items.first { item in
      if case .feedback(let feedback) = item { return feedback.readAt == nil }
      return false
    }
    return .position(unread?.id ?? items.last?.id)
  }

  enum Presentation { case loading, empty, failed, content }

  static func presentation(
    entryReady: Bool, hasItems: Bool, hasLoadError: Bool
  ) -> Presentation {
    guard entryReady else { return .loading }
    if hasItems { return .content }
    return hasLoadError ? .failed : .empty
  }

  enum EntryAction { case reveal, align, release, none }

  struct EntryGeometry: Equatable {
    let row: CGRect
    let viewportHeight: CGFloat
    let bottomInContent: CGFloat

    func action(after previous: Self, presented: Bool) -> EntryAction {
      guard viewportHeight > 0, row.height > 0 else { return .none }
      let visibleHeight = min(row.maxY, viewportHeight) - max(row.minY, 0)
      if !presented {
        let threshold = min(row.height, viewportHeight) * feedbackReadVisibilityThreshold
        return row.maxY <= viewportHeight + 1 && visibleHeight >= threshold ? .reveal : .align
      }
      guard abs(row.maxY - previous.row.maxY) > 1,
        abs(row.maxY - viewportHeight) > 1
      else { return .none }
      // A poster resize moves the row inside the content. Native scrolling
      // moves it only inside the viewport, including keyboard and VoiceOver paging.
      return abs(bottomInContent - previous.bottomInContent) > 1 ? .align : .release
    }
  }

  static func merged(
    messages: [ChatMessage],
    plan: DashboardPlanNotice?,
    feedback: [CoachFeedback]
  ) -> [StudentChatTimelineItem] {
    merged(chatItems: messages.map { .message($0) }, plan: plan, feedback: feedback)
  }

  static func merged(
    chatItems: [ChatTimelineItem], plan: DashboardPlanNotice?, feedback: [CoachFeedback]
  ) -> [StudentChatTimelineItem] {
    var items = chatItems.map(StudentChatTimelineItem.chat)
    if let plan {
      items.append(.plan(plan))
    }
    items.append(contentsOf: feedback.map(StudentChatTimelineItem.feedback))
    return items.sorted { lhs, rhs in
      if lhs.occurredAt == rhs.occurredAt {
        return lhs.id < rhs.id
      }
      return lhs.occurredAt < rhs.occurredAt
    }
  }

  static func visibleFraction(card: CGRect, viewport: CGRect) -> Double {
    guard card.height > 0 else { return 0 }
    let visibleHeight = max(
      0,
      min(card.maxY, viewport.maxY) - max(card.minY, viewport.minY)
    )
    return min(1, visibleHeight / card.height)
  }

  static func videoLabel(
    for video: CoachFeedbackVideo?,
    locale: Locale = .current
  ) -> String {
    guard let video else {
      return StudentStrings.localized(.studentChatTimeline001, locale: locale)
    }
    let exercise =
      StudentExerciseName.display(video, locale: locale)
      ?? StudentStrings.localized(.studentRootView002, locale: locale)
    // Mockup 643 fixed copy has no space after 我的: 我的深蹲 · 第 1 组.
    var parts = [
      StudentStrings.replacing(
        .studentChatTimeline002,
        values: ["\(exercise)"],
        locale: locale
      )
    ]
    if let setIndex = video.setIndex {
      parts.append(
        StudentStrings.replacing(
          .studentChatTimeline003,
          values: ["\(SetIndexDisplay.number(forZeroBasedIndex: setIndex))"],
          locale: locale
        ))
    }
    return parts.joined(separator: " · ")
  }

  @MainActor
  static func loadOlderPreservingPosition(
    in viewModel: ConversationViewModel,
    plan: DashboardPlanNotice?,
    feedback: [CoachFeedback]
  ) async -> String? {
    let anchor = merged(
      chatItems: viewModel.timelineItems,
      plan: plan,
      feedback: feedback
    ).first?.id
    await viewModel.loadOlder()
    return anchor
  }
}

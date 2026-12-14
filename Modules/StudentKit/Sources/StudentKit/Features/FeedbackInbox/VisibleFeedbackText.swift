import ChatUI
import CoreModels
import SwiftUI

struct VisibleFeedbackText: ViewModifier {
  let item: CoachFeedback
  let active: Bool
  let opened: FeedbackVisit?
  var videoCover = false
  @Environment(\.scenePhase) private var scene
  @State private var visible = false
  @State private var impression: FeedbackVisit?

  func body(content: Content) -> some View {
    content
      .onGeometryChange(for: Bool.self) { proxy in
        guard let viewport = proxy.bounds(of: .scrollView) else { return false }
        let frame = CGRect(origin: .zero, size: proxy.size)
        return StudentChatTimeline.visibleFraction(card: frame, viewport: viewport)
          >= StudentChatTimeline.feedbackReadVisibilityThreshold
      } action: {
        visible = $0
      }
      .task(id: visible && active && scene == .active && !item.isRemoved) {
        guard visible, active, scene == .active, !item.isRemoved else { return }
        if impression == nil { impression = opened ?? FeedbackVisit(item: item, entry: "coach") }
        guard let impression else { return }
        if videoCover {
          impression.record("shown", kind: "video")
        } else if !item.text.isEmpty {
          impression.record("shown", kind: "text")
          await impression.readWhileVisible()
        }
      }
  }
}

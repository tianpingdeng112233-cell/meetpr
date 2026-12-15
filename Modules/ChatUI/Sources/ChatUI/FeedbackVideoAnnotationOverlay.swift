import SwiftUI

@MainActor
@available(iOS 17.0, macOS 14.0, *)
struct FeedbackVideoAnnotationOverlay: View {
  let url: URL
  let close: () -> Void
  let loadFailed: () -> Void
  var visit: FeedbackVisit?
  var markerID: UUID?
  @Environment(\.scenePhase) private var scene
  @State private var started: TimeInterval?
  @State private var elapsed: TimeInterval = 0

  private func visibility(_ visible: Bool) {
    guard let visit, let markerID else { return }
    let now = ProcessInfo.processInfo.systemUptime
    if visible && started == nil {
      visit.record("displayed", kind: "annotation", markerID: markerID)
      started = now
    } else if !visible, let started {
      elapsed += max(0, now - started)
      self.started = nil
    }
  }

  var body: some View {
    Button(action: close) {
      AsyncImage(url: url) { phase in
        switch phase {
        case .empty:
          ProgressView()
            .tint(.white)
            .accessibilityLabel(ChatStrings.refreshing)
        case .success(let image):
          image
            .resizable()
            .scaledToFit()
            .onChange(of: scene, initial: true) { _, phase in visibility(phase == .active) }
            .onDisappear {
              visibility(false)
              if elapsed > 0 {
                visit?.record(
                  "dwell", kind: "annotation", markerID: markerID, duration: Int(elapsed * 1000))
              }
            }
        case .failure:
          Color.clear
            .task(id: url) {
              visit?.record("display_failed", kind: "annotation", markerID: markerID)
              loadFailed()
            }
        @unknown default:
          Color.clear
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color.black)
      .contentShape(.rect)
    }
    .accessibilityLabel(ChatStrings.closeAnnotation)
    .accessibilityIdentifier("feedback.video.annotationOverlay")
  }
}

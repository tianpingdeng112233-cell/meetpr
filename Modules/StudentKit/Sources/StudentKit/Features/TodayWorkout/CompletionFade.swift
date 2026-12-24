import DesignSystem
import SwiftUI

struct CompletionFade: ViewModifier {
  let delay: TimeInterval
  var onReveal: (() -> Void)?

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var visible = false

  func body(content: Content) -> some View {
    content
      .opacity(visible || reduceMotion ? 1 : 0)
      .task(id: reduceMotion) {
        guard !visible || reduceMotion else { return }
        await reveal(reduceMotion: reduceMotion)
      }
      .onChange(of: reduceMotion) { _, isOn in
        // Latch visibility so a Reduce Motion round-trip cannot re-hide content.
        if isOn { visible = true }
      }
  }

  func reveal(
    reduceMotion: Bool,
    sleep: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  ) async {
    if !reduceMotion {
      do { try await sleep(.seconds(delay)) } catch { return }
    }
    guard !Task.isCancelled else { return }
    if reduceMotion {
      visible = true
    } else {
      guard !visible else { return }
      withAnimation(.linear(duration: MeetPRMotion.completionFadeDuration)) {
        visible = true
      }
    }
    onReveal?()
  }
}

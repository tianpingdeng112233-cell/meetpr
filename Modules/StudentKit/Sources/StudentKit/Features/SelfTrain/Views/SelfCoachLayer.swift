import DesignSystem
import SwiftUI

extension SelfTrainStore {
  var coachVisible: Bool { !choice && ledger.mode == .coached }
}

/// This layer has one stable identity per account. The independent shell is a sibling.
struct SelfCoachLayer<Content: View>: View {
  let store: SelfTrainStore
  @Binding var opened: Bool
  @ViewBuilder var content: () -> Content
  @Environment(\.isStudentPresentationBlocked) private var blocked

  var body: some View {
    let visible = store.coachVisible
    if visible || opened {
      content()
        .environment(\.isStudentPresentationBlocked, blocked || !visible)
        .onAppear { opened = true }
        .disabled(!visible)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
    }
  }
}

#if os(iOS)
  /// Keep one hosting controller, including the tab hosts it owns. Only the visible
  /// mode can reach the window's presentation and keyboard responder chains.
  struct SelfCoachHost<Content: View>: View {
    let store: SelfTrainStore
    let content: Content
    @Environment(\.scenePhase) private var phase
    @Environment(\.submitStudentAppFeedback) private var feedback
    @Environment(\.isStudentPresentationBlocked) private var blocked
    @State private var hosts = StudentTabHostStore()
    @State private var launching = false

    var body: some View {
      let visible = store.coachVisible
      let launch = $launching
      StudentTabAccessibilityHost(
        id: .coach,
        rootView: content.environment(store)
          .environment(\.scenePhase, phase)
          .environment(\.submitStudentAppFeedback, feedback)
          .environment(\.isStudentPresentationBlocked, blocked)
          .disabled(!visible)
          .onPreferenceChange(LaunchBlockingPreferenceKey.self) { value in
            Task { @MainActor in launch.wrappedValue = value }
          },
        store: hosts, accessibilityElementsHidden: !visible, isolatesPresentations: true
      )
      // The hosted tree applies the safe area itself. Keep its background and overlays edge to edge.
      .ignoresSafeArea()
      .preference(key: LaunchBlockingPreferenceKey.self, value: visible && launching)
    }
  }
#endif

import Networking
import SwiftUI
import Testing
import UIKit

@testable import StudentKit

/// The coached app sits in its own hosting controller. It must still own the whole window,
/// otherwise white strips show behind the status bar and overlays stop short of the edges.
@MainActor
struct CoachedLayoutTests {
  @Test func hostedCoachedScreensReachEveryEdge() async throws {
    let scene = try #require(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    window.windowLevel = .alert
    defer { window.isHidden = true }
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let store = SelfTrainStore(
      launching: UUID(), file: file,
      api: APIClient(transport: { _ in throw URLError(.notConnectedToInternet) }),
      token: { "test" })
    defer {
      store.stop()
      try? FileManager.default.removeItem(at: file)
    }
    try #require(store.coachVisible)
    var background = CGRect.zero
    var insets = EdgeInsets()
    let content = Color.clear
      .onGeometryChange(for: EdgeInsets.self) {
        $0.safeAreaInsets
      } action: {
        insets = $0
      }
      .background {
        Color.clear
          .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .global)
          } action: {
            background = $0
          }
          .ignoresSafeArea()
      }
    window.rootViewController = UIHostingController(
      rootView: SelfCoachHost(store: store, content: content))
    window.makeKeyAndVisible()
    for _ in 0..<100 where background == .zero { try await Task.sleep(for: .milliseconds(20)) }

    try #require(window.safeAreaInsets.top > 0 && window.safeAreaInsets.bottom > 0)
    #expect(background == window.bounds)
    #expect(insets.top == window.safeAreaInsets.top)
    #expect(insets.bottom == window.safeAreaInsets.bottom)
  }
}

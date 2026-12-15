#if DEMO_USER_STUDENT && targetEnvironment(simulator)
  import ChatUI
  import CoreModels
  import SwiftUI
  import XCTest

  @testable import AppShell
  @testable import StudentKit

  /// The demo intentionally disables analytics. Render just the sheet in a test
  /// window so reviewing its actions never changes consent or starts a session.
  final class AnalyticsNoticeHostTests: XCTestCase {
    @MainActor
    func testNoticeFitsInASheet() async throws {
      try await render("AnalyticsNotice") {
        AnalyticsPrivacyNotice(buildTrack: .china, onConfirm: {}, onDecline: {})
          .interactiveDismissDisabled()
      }
      try await render("AnalyticsNoticeGlobal") {
        AnalyticsPrivacyNotice(buildTrack: .global, onConfirm: {}, onDecline: {})
          .interactiveDismissDisabled()
      }
    }

    @MainActor
    func testLongNoticeScrollsToTheEnd() async throws {
      try await render("AnalyticsNoticeLarge", scrollToEnd: true) {
        AnalyticsPrivacyNotice(buildTrack: .china, onConfirm: {}, onDecline: {})
          .dynamicTypeSize(.xxxLarge)
          .preferredColorScheme(.dark)
          .interactiveDismissDisabled()
      }
    }

    @MainActor
    func testQuickLogFromSheetWritesTheChosenRows() async throws {
      let student = StudentDemoSeed.studentID
      let now = Date()
      let plan = StudentDemoSeed.makePlanView(today: now, todayOffset: 2)
      let store = InMemoryPlanStore(seed: [student: plan])
      let logs = InMemoryStudentTrainingLogRepository()
      let model = TodayWorkoutViewModel(
        plans: InMemoryStudentPlanRepository(store: store, now: { now }), logs: logs, now: { now })
      let day = plan.days[2]
      await model.load(dayID: day.id, studentID: student)
      let selection = try XCTUnwrap(model.makeQuickLogPlan())
      try await render("QuickLog") {
        QuickLogSheet(day: day, weekCode: "W1D3", plan: selection, viewModel: model, onSuccess: {})
      }
      let outcome = await model.quickLog(plan: selection)
      XCTAssertEqual(outcome, .completed)
      let saved = try await logs.fetchLogs(
        studentID: student, in: Date.distantPast...Date.distantFuture)
      XCTAssertFalse(saved.isEmpty)
      XCTAssertEqual(saved.count, selection.entries(studentID: student).count)
    }

    @MainActor
    func testVideoSelectionWaitsForExplicitSend() async throws {
      let user = ChatDemoSeed.studentUserID
      let repository = InMemoryChatRepository(
        currentUserID: user, seed: ChatDemoSeed(conversations: [], messagesByConversationID: [:]))
      let coordinator = ChatSendCoordinator(repository: repository, currentUserID: user)
      let conversation = UUID()
      let id = UUID()
      let source = SetRefSourceSnapshot(
        source: .logged, exerciseName: "硬拉", setNumber: 1, setTotal: 3, weightKg: "175", reps: 3,
        repsMax: nil, rpe: "8.5", dayDate: "2026-12-14", setLogId: id, planSetId: nil)
      for state in [SetRefShareVideo.State.ready, .failed] {
        let clip = SetRefShareVideo(state: state) { nil }
        let context = SetRefSharingContext(load: {
          [SetRefShareCandidate(id: id, source: source, video: clip, weekCode: "W1D3")]
        })
        try await render(state == .ready ? "Attached" : "Retry") {
          SetRefSharePicker(
            context: context, conversationID: conversation,
            coordinator: coordinator, initialSetLogID: id,
            onStaged: { XCTFail("Selecting a video cannot send a message") })
        }
        XCTAssertTrue(coordinator.outbox(in: conversation).isEmpty)
      }
    }

    @MainActor
    private func render<Sheet: View>(
      _ name: String, scrollToEnd: Bool = false, @ViewBuilder sheetContent: @escaping () -> Sheet
    ) async throws {
      let scene = try XCTUnwrap(
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
      let window = UIWindow(windowScene: scene)
      window.windowLevel = .alert
      defer {
        window.isHidden = true
        window.rootViewController = nil
      }
      let host = UIHostingController(
        rootView: Color.clear.sheet(isPresented: .constant(true)) {
          sheetContent()
        })
      window.rootViewController = host
      window.makeKeyAndVisible()
      try await Task.sleep(for: .seconds(1))
      let sheet = try XCTUnwrap(host.presentedViewController?.view)
      XCTAssertGreaterThan(sheet.bounds.height, 0)
      XCTAssertLessThanOrEqual(sheet.bounds.height, window.bounds.height)
      capture(name, window: window)
      if scrollToEnd {
        let scroll = try XCTUnwrap(overflowingBody(in: sheet))
        let bottom = scroll.contentSize.height - scroll.bounds.height
        scroll.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(scroll.contentOffset.y, bottom, accuracy: 1)
        capture(name + "End", window: window)
      }
    }

    @MainActor
    private func overflowingBody(in view: UIView) -> UIScrollView? {
      if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height {
        return scroll
      }
      for child in view.subviews {
        if let body = overflowingBody(in: child) { return body }
      }
      return nil
    }

    @MainActor
    private func capture(_ name: String, window: UIWindow) {
      let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
      }
      let attachment = XCTAttachment(image: image)
      attachment.name = name
      attachment.lifetime = .keepAlways
      add(attachment)
    }
  }
#endif

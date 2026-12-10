import XCTest

@MainActor
final class StudentChatFirstMessageTests: XCTestCase {
  func testFirstTextIsVisibleWithoutScrolling() {
    continueAfterFailure = false
    let app = XCUIApplication(bundleIdentifier: "com.meetpr.app")
    app.launchArguments = [
      "-student-empty-state", "empty-conversation", "-AppleLanguages", "(zh-Hans)",
    ]
    app.launch()
    let coach = app.buttons["教练"]
    XCTAssertTrue(coach.waitForExistence(timeout: 10))
    coach.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    let input = app.textFields.firstMatch
    if !input.waitForExistence(timeout: 3) { coach.tap() }
    XCTAssertTrue(input.waitForExistence(timeout: 4))
    let greeting = app.staticTexts.containing(
      NSPredicate(format: "label CONTAINS %@", "打个招呼")
    ).firstMatch
    XCTAssertTrue(greeting.exists)
    capture(app, "empty")
    input.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    input.typeText("111")
    XCTAssertEqual(input.value as? String, "111")
    // Pace the manual repro without requiring a software keyboard.
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
    capture(app, "composed")
    let send = app.buttons["发送"]
    let sender = send.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    sender.tap()
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
    capture(app, "after-tap")
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 1.5))
    capture(app, "sent")
    let tree = XCTAttachment(string: app.debugDescription)
    tree.name = "sent-tree"
    tree.lifetime = .keepAlways
    add(tree)
    XCTAssertEqual(app.state, .runningForeground)
    XCTAssertFalse(greeting.exists)
    XCTAssertNotEqual(input.value as? String, "111")
    let timeline = app.scrollViews.containing(.staticText, identifier: "111").firstMatch
    let bubble = timeline.staticTexts["111"]
    XCTAssertTrue(bubble.exists)
    XCTAssertFalse(bubble.frame.isEmpty)
    XCTAssertTrue(
      timeline.frame.contains(bubble.frame), "气泡 \(bubble.frame) 超出视口 \(timeline.frame)")
    XCTAssertTrue(bubble.isHittable)
  }
  private func capture(_ app: XCUIApplication, _ name: String) {
    let attachment = XCTAttachment(screenshot: app.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}

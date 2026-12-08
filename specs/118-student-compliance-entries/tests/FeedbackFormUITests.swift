import Network
import XCTest

@MainActor
final class FeedbackFormUITests: XCTestCase {
  private let app = XCUIApplication(bundleIdentifier: "com.meetpr.comply118qa")

  func testSuccessfulReceiptReturnsToHelp() throws {
    continueAfterFailure = false
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    let listener = try NWListener(using: parameters)
    let ready = expectation(description: "Loopback ready")
    let posted = expectation(description: "Feedback POST")
    let releaseResponse = DispatchSemaphore(value: 0)
    listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
    listener.newConnectionHandler = { connection in
      connection.start(queue: .global())
      connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
        if let data, data.starts(with: "POST /student/feedback ".utf8) {
          posted.fulfill()
          _ = releaseResponse.wait(timeout: .now() + 30)
        }
        let response =
          "HTTP/1.1 201 Created\r\nContent-Length: 11\r\nConnection: close\r\n\r\n"
          + #"{"ok":true}"#
        connection.send(
          content: Data(response.utf8),
          completion: .contentProcessed { _ in
            connection.cancel()
          })
      }
    }
    listener.start(queue: .global())
    defer {
      releaseResponse.signal()
      listener.cancel()
    }
    wait(for: [ready], timeout: 5)
    app.launchEnvironment["MEETPR_API_BASE_URL"] =
      "http://127.0.0.1:\(try XCTUnwrap(listener.port))"
    openFeedback()
    let submit = app.buttons["提交"]
    XCTAssertTrue(submit.waitForExistence(timeout: 5))
    let emptyEnabled = submit.isEnabled
    shot("submit-disabled")
    app.textViews.firstMatch.tap()
    app.textViews.firstMatch.typeText("QA feedback sample")
    let readyToTap = submit.isEnabled && submit.isHittable
    shot("submit-enabled")
    submit.tap()
    wait(for: [posted], timeout: 5)
    XCTAssertEqual([emptyEnabled, readyToTap, submit.isEnabled], [false, true, false])
    shot("submit-submitting")
    releaseResponse.signal()
    XCTAssertTrue(any("已收到，我们会发邮件回复你").waitForExistence(timeout: 8))
    XCTAssertTrue(any("常见问题").exists)
  }

  private func openFeedback() {
    app.launchArguments = [
      "-spec085-onboarding", "-meetpr.appearance", "light",
      "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
    ]
    app.launch()
    let confirm = app.buttons["知道了"]
    if confirm.waitForExistence(timeout: 2) { confirm.tap() }
    let settings = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "设置")).firstMatch
    XCTAssertTrue(settings.waitForExistence(timeout: 8))
    settings.tap()
    let help = app.buttons["compliance.help"]
    for _ in 0..<4 where !help.isHittable { app.swipeUp() }
    help.tap()
    app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "意见反馈")).firstMatch.tap()
  }

  private func any(_ text: String) -> XCUIElement {
    app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text))
      .firstMatch
  }

  private func shot(_ name: String) {
    let attachment = XCTAttachment(screenshot: app.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
